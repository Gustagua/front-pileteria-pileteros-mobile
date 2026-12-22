// lib/infra/sync/runtime/engine_sync_actions.dart
//
// Lo que la pantalla «Sincronización» le pide al motor, conectado al motor real
// (SYNC-32, M-39b, mobile#73). Implementa el puerto [SyncActions] de la
// pantalla.
//
// - «Sincronizar ahora»: un ciclo manual del motor (manda también lo que espera
//   su próximo intento por una falla pasajera; no se saltea un 429).
// - «Reintentar»: el trabajo inválido vuelve a pendiente y se pide un ciclo.
// - «Descartar»: una foto se descarta **con constancia** (P-10, contrato de
//   sincronización §4: `sign-upload` con `accion: "descartar"`) y recién
//   después sale de la cola; si el servidor no se entera, la foto se queda
//   donde está y se avisa (nunca se pierde en silencio).
// - «Exportar»: el archivo para soporte ([SyncJobExporter]).
// - «Sacar de nuevo» (decisión del orquestador, 20/12/2026, P3): la foto nueva
//   es otro trabajo de foto del mismo reporte y reemplaza a la vieja. La vieja
//   se descarta **sin constancia** (la foto sí se sacó): sale de la cola sin
//   avisarle al servidor.

import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../../../domain/services/photo_capture_service.dart';
import '../../../data/services/sync_job_exporter.dart';
import '../../../presentation/features/sync/sync_actions.dart';
import '../adapters/photo_job_payload.dart';
import '../adapters/sign_upload_client.dart';
import '../jobs/report_job_enqueuer.dart' show photoJobId;

/// Qué pasó cuando algo que se pidió no se pudo hacer. Nunca se le muestra al
/// piletero: la pantalla dice su propio texto. Va al registro para soporte.
final class SyncActionFailure implements Exception {
  const SyncActionFailure(this.reason);

  final String reason;

  @override
  String toString() => 'SyncActionFailure($reason)';
}

class EngineSyncActions implements SyncActions {
  EngineSyncActions({
    required SyncEngine? Function() engine,
    required JobStore? Function() store,
    required SignUploadApi Function() signUpload,
    required SyncJobExporter exporter,
    required Future<PhotoCaptureResult> Function({required String reportId})
    capturePhoto,
    required PhotoPaths paths,
    Future<int> Function(String absolutePath)? fileLength,
    DateTime Function()? now,
    LoggerPort logger = const NullLogger(),
  }) : _engine = engine,
       _store = store,
       _signUpload = signUpload,
       _exporter = exporter,
       _capturePhoto = capturePhoto,
       _paths = paths,
       _fileLength = fileLength ?? ((path) => File(path).length()),
       _now = now ?? DateTime.now,
       _logger = logger;

  /// Se leen en cada llamada: el motor puede no haber arrancado todavía.
  final SyncEngine? Function() _engine;
  final JobStore? Function() _store;
  final SignUploadApi Function() _signUpload;
  final SyncJobExporter _exporter;
  final Future<PhotoCaptureResult> Function({required String reportId})
  _capturePhoto;
  final PhotoPaths _paths;
  final Future<int> Function(String absolutePath) _fileLength;
  final DateTime Function() _now;
  final LoggerPort _logger;

  SyncEngine _requireEngine() {
    final engine = _engine();
    if (engine == null) {
      throw const SyncActionFailure('el motor de envío no arrancó');
    }
    return engine;
  }

  JobStore _requireStore() {
    final store = _store();
    if (store == null) {
      throw const SyncActionFailure('el almacén de envíos no arrancó');
    }
    return store;
  }

  @override
  Future<void> syncNow() async {
    await _requireEngine().syncNow();
  }

  @override
  Future<void> retry(String jobId) async {
    final engine = _requireEngine();
    await engine.requeue(jobId);
    // No se espera el ciclo: una subida puede durar minutos y el botón tiene
    // que volver a habilitarse en seguida. El resultado lo muestra la lista.
    unawaited(
      engine.syncNow().then<void>(
        (_) {},
        onError: (Object error) => _logger.warn(
          'No se pudo pedir un ciclo tras «Reintentar»',
          ctx: {'event': 'sync_retry_cycle_failed', 'error': error.toString()},
        ),
      ),
    );
  }

  @override
  Future<List<String>> discard(String jobId) async {
    final engine = _requireEngine();
    final store = _requireStore();
    final job = await store.get(jobId);
    // Ya no está (otra acción lo sacó antes): no hay nada que hacer.
    if (job == null) return const [];

    if (job.type == JobType.photo) {
      // Con constancia: el servidor tiene que enterarse antes de que la foto
      // salga de la cola. Si falla (sin red, por ejemplo) lanza y la foto
      // queda donde estaba.
      final payload = _readPhotoPayload(job);
      if (payload != null) {
        await _signUpload().discard(photoId: payload.photoId);
      }
      // Con los datos dañados (`payload_invalido`) no hay un `photoId` de
      // fiar: se saca de la cola igual, sin constancia, para que el piletero
      // no quede trabado (la pantalla le ofrece justo esta salida).
    }

    final removed = await engine.discard([jobId]);
    if (removed.isEmpty) {
      throw const SyncActionFailure('el motor no descartó el trabajo');
    }
    _logger.info(
      'Trabajo descartado por el piletero',
      ctx: {
        'event': 'sync_job_discarded',
        'tipo': job.type.wireName,
        'sacados': removed.length,
      },
    );
    return removed;
  }

  /// Los datos de la foto, o `null` si están dañados (el motor la dejó inválida
  /// con `payload_invalido`): no se puede ni avisarle al servidor ni leer su
  /// reporte, pero tiene que poder salir de la cola.
  PhotoJobPayload? _readPhotoPayload(SyncJob job) {
    try {
      return PhotoJobPayload.fromJson(job.payload);
    } on FormatException catch (error) {
      _logger.warn(
        'Foto de la cola con datos dañados',
        ctx: {'event': 'sync_photo_payload_unreadable', 'error': error.message},
      );
      return null;
    }
  }

  @override
  Future<void> export(String jobId) => _exporter.export(jobId);

  @override
  Future<bool> retakePhoto(String jobId) async {
    final engine = _requireEngine();
    final store = _requireStore();
    final old = await store.get(jobId);
    if (old == null || old.type != JobType.photo) {
      throw const SyncActionFailure('no es una foto de la cola');
    }
    final payload = _readPhotoPayload(old);
    // Con los datos dañados el reporte sale del grupo de la foto.
    final reportLocalId = payload?.reportLocalId ?? old.group;
    if (reportLocalId == null) {
      throw const SyncActionFailure('la foto no dice de qué reporte es');
    }

    final captured = await _capturePhoto(reportId: reportLocalId);
    final file = switch (captured) {
      PhotoCaptureSuccess(:final photo) => photo.file,
      PhotoCaptureCancelled() => null,
      PhotoCaptureError() => throw const SyncActionFailure(
        'no se pudo sacar la foto',
      ),
    };
    if (file == null) return false;

    final relative = await _paths.toRelative(file.path);
    final bytes = await _fileLength(file.path);
    if (bytes <= 0) throw const SyncActionFailure('la foto nueva está vacía');

    // La foto nueva cuelga del mismo reporte que la vieja (si el reporte sigue
    // en la cola; uno ya purgado no se puede esperar).
    final reportId = old.group;
    final reportStillThere = reportId != null && await store.get(reportId) != null;
    final newJob = NewJob(
      id: photoJobId(reportLocalId, relative),
      type: JobType.photo,
      ownerId: old.ownerId,
      createdAt: _now(),
      dependsOn: [if (reportStillThere) reportId],
      group: old.group,
      payload: PhotoJobPayload.forCapturedFile(
        photoId: photoJobId(reportLocalId, relative),
        reportLocalId: reportLocalId,
        relativePath: relative,
        bytes: bytes,
      ).toJson(),
    );

    // Primero entra la nueva: la foto que el piletero acaba de sacar nunca se
    // pierde. Después sale la vieja, sin constancia (la foto sí se sacó).
    await store.enqueueAll([newJob]);
    final removed = await engine.discard([jobId]);
    if (removed.isEmpty) {
      throw const SyncActionFailure('no se pudo sacar la foto vieja de la cola');
    }
    _logger.info(
      'Foto sacada de nuevo por el piletero',
      ctx: {'event': 'sync_photo_retaken'},
    );
    return true;
  }
}
