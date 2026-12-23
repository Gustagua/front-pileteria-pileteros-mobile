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
// - «Sacar de nuevo» (decisión del orquestador, 20/12/2026, P3, y de Cristian,
//   22/12/2026, «El servidor reemplaza», mobile#147): la foto nueva es otro
//   trabajo de foto del mismo reporte y reemplaza a la vieja. La vieja sale de
//   la cola **sin constancia** (la foto sí se sacó); el trabajo nuevo anota a
//   quién reemplaza y el subidor se lo avisa al servidor. El archivo viejo lo
//   borra la limpieza, recién cuando el servidor confirmó.

import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../../../domain/services/photo_capture_service.dart';
import '../../../data/services/sync_job_exporter.dart';
import '../../../presentation/features/sync/sync_actions.dart';
import '../../../presentation/features/sync/sync_texts.dart'
    show discardedPhotoCode;
import '../adapters/photo_job_payload.dart';
import '../adapters/photo_replacement.dart';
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
    Future<void> Function(
      String reportLocalId,
      String oldRelativePath,
      String newRelativePath,
    )?
    replaceDraftPhoto,
    Duration signTimeout = const Duration(seconds: 30),
    DateTime Function()? now,
    LoggerPort logger = const NullLogger(),
  }) : _engine = engine,
       _store = store,
       _signUpload = signUpload,
       _exporter = exporter,
       _capturePhoto = capturePhoto,
       _paths = paths,
       _fileLength = fileLength ?? ((path) => File(path).length()),
       _replaceDraftPhoto = replaceDraftPhoto,
       _signTimeout = signTimeout,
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

  /// Pone la foto nueva en el lugar de la vieja en el borrador del reporte.
  final Future<void> Function(
    String reportLocalId,
    String oldRelativePath,
    String newRelativePath,
  )?
  _replaceDraftPhoto;
  final Duration _signTimeout;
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
  Future<DiscardReport> discard(String jobId) async {
    final engine = _requireEngine();
    final store = _requireStore();
    final job = await store.get(jobId);
    // Ya no está (otra acción lo sacó antes): no hay nada que hacer.
    if (job == null) return const DiscardReport([]);

    var originalStays = false;
    // Una foto que el servidor ya descartó solo sale de la cola: avisarle otra
    // vez podría dejar una segunda constancia.
    if (job.type == JobType.photo && job.lastError?.code != discardedPhotoCode) {
      // Con constancia: el servidor tiene que enterarse antes de que la foto
      // salga de la cola. Si falla (sin red, por ejemplo) lanza y la foto
      // queda donde estaba.
      final payload = _readPhotoPayload(job);
      if (payload != null) {
        originalStays = await _discardOnServer(payload);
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
    return DiscardReport(removed, originalStays: originalStays);
  }

  /// Descarta en el servidor la foto de [payload]. Si reemplaza a otra que el
  /// servidor todavía espera, primero hace el reemplazo: la constancia queda
  /// una sola vez, sobre la nueva, y el reporte no espera la vieja para
  /// siempre. Si la original ya había llegado no hay nada que descartar y
  /// devuelve `true`.
  Future<bool> _discardOnServer(PhotoJobPayload payload) async {
    final api = _signUpload();
    if (payload.replaces.isNotEmpty) {
      try {
        final original = await replaceOnServer(
          api: api,
          payload: payload,
          bytes: payload.bytes,
          timeout: _signTimeout,
        );
        if (original != null) {
          await _moveDraftPhoto(
            payload.reportLocalId,
            payload.relativePath,
            original.relativePath,
          );
          return true;
        }
      } on SignUploadException catch (error) {
        // El servidor ya no espera la vieja o no deja reemplazarla: queda
        // descartar la nueva. Cualquier otra falla (sin red, 5xx) corta acá y
        // la foto sigue en la cola.
        const nothingToReplace = {
          discardedPhotoCode,
          'dato_repetido',
          'sin_acceso',
        };
        if (!nothingToReplace.contains(error.code)) rethrow;
      }
    }
    await api.discard(photoId: payload.photoId);
    return false;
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

    // Un «Sacar de nuevo» cortado entre guardar la nueva y sacar la vieja: la
    // nueva ya está en la cola (encolar otra chocaría en el servidor, «la vieja
    // ya se reemplazó por otra»), así que solo se termina lo que faltaba.
    final leftover = await _replacementOf(store, old);
    if (leftover != null) {
      await _moveDraftPhoto(
        reportLocalId,
        payload?.relativePath,
        leftover.relativePath,
      );
      await _removeReplaced(engine, jobId);
      return true;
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
        // La vieja y las que ella ya reemplazaba: ninguna pudo haber llegado al
        // servidor todavía, así que el subidor repite la cadena entera.
        replaces: [
          ...?payload?.replaces,
          ReplacedPhoto(
            photoId: payload?.photoId ?? old.id,
            relativePath: payload?.relativePath,
          ),
        ],
      ).toJson(),
    );

    // Primero entra la nueva: la foto que el piletero acaba de sacar nunca se
    // pierde. Después sale la vieja, sin constancia (la foto sí se sacó).
    await store.enqueueAll([newJob]);
    await _moveDraftPhoto(reportLocalId, payload?.relativePath, relative);
    await _removeReplaced(engine, jobId);
    return true;
  }

  Future<void> _removeReplaced(SyncEngine engine, String jobId) async {
    final removed = await engine.discard([jobId]);
    if (removed.isEmpty) {
      throw const SyncActionFailure('no se pudo sacar la foto vieja de la cola');
    }
    _logger.info(
      'Foto sacada de nuevo por el piletero',
      ctx: {'event': 'sync_photo_retaken'},
    );
  }

  /// La foto de la cola que ya reemplaza a [old], o `null`.
  Future<PhotoJobPayload?> _replacementOf(JobStore store, SyncJob old) async {
    final jobs = await store.list(ownerId: old.ownerId, group: old.group);
    for (final job in jobs) {
      if (job.type != JobType.photo || job.id == old.id) continue;
      final payload = _readPhotoPayload(job);
      if (payload != null &&
          payload.replaces.any((replaced) => replaced.photoId == old.id)) {
        return payload;
      }
    }
    return null;
  }

  /// El borrador del reporte pasa a nombrar [newRelativePath] donde nombraba
  /// [oldRelativePath]. Si no se puede, el reemplazo sigue igual: lo único que
  /// pasa es que un archivo se queda en el teléfono.
  Future<void> _moveDraftPhoto(
    String reportLocalId,
    String? oldRelativePath,
    String? newRelativePath,
  ) async {
    if (oldRelativePath == null || newRelativePath == null) return;
    try {
      await _replaceDraftPhoto?.call(
        reportLocalId,
        oldRelativePath,
        newRelativePath,
      );
    } on Object catch (error) {
      _logger.warn(
        'No se pudo cambiar la foto en el borrador',
        ctx: {'event': 'sync_draft_photo_replace_failed', 'error': '$error'},
      );
    }
  }
}
