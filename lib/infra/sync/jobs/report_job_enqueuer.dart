// lib/infra/sync/jobs/report_job_enqueuer.dart
//
// Cambio de vía de los reportes y sus fotos (SYNC-26, mobile#42): un reporte
// terminado se encola en el motor nuevo, no en la cola vieja
// (`report_queue_modular_box`), que deja de escribirse.
//
// Decisiones que mandan sobre lo que dice el informe (sync-mobile.md §5.13):
//
// - Cristian, 18/12/2026, «Usuarios hoy»: no hay nadie usando la app. No se
//   migran los ítems de la cola vieja ni se consulta al servidor por reportes
//   «migrados». Lo que haya quedado en `report_queue_modular_box` no se envía
//   ni se toca (lo retira #44).
// - Cristian, 18/12/2026, «Rep. y fotos»: primero el reporte y después las
//   fotos. Cada foto espera a su reporte (`dependsOn`) y el reporte declara los
//   ids de sus fotos (`p_fotos`), así la web muestra «faltan N fotos».

import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';
import 'package:uuid/uuid.dart';

import '../../../domain/core/missing_photos_failure.dart';
import '../../../domain/core/result.dart';
import '../../storage/adapters/report_draft_model.dart';
import '../adapters/photo_job_payload.dart';

/// Aviso cuando el almacén del motor no arrancó o falló al guardar. Dice qué
/// pasó y qué hacer; el borrador no se toca.
const String reportNotQueuedMessage =
    'No se pudo preparar el envío del reporte. Tu borrador sigue guardado: '
    'intentá enviarlo de nuevo.';

/// Aviso cuando una foto del borrador ya no tiene su archivo en el teléfono (o
/// está vacío). Dice qué pasó y qué hacer: no se envía un reporte sin una foto
/// que el piletero sacó, y qué hacer con ella lo elige él. La pantalla le
/// ofrece «Volver a sacarla» o «Enviar sin esa foto» (`MissingPhotosFailure`).
const String reportPhotoMissingMessage =
    'Una de las fotos del reporte ya no está en el teléfono, así que no se '
    'pudo preparar el envío. Volvé a sacarla o enviá el reporte sin esa foto. '
    'Tu borrador sigue guardado.';

/// Aviso cuando no hay sesión para firmar el trabajo.
const String reportWithoutSessionMessage =
    'No se pudo preparar el envío del reporte porque no hay una sesión '
    'iniciada. Tu borrador sigue guardado: iniciá sesión y enviá el reporte '
    'de nuevo.';

/// Espacio de nombres de los ids de foto (UUID v5 sobre el borrador y la ruta).
/// Es fijo: cambiarlo cambiaría el id de toda foto ya encolada.
const String _photoIdNamespace = '6f1d3f0e-6f0c-5c1e-9f1a-5c2b2e0a7a42';

/// El id de la foto de [reportLocalId] cuyo archivo es [relativePath].
///
/// Se deriva del borrador y de la ruta (UUID v5), no se inventa al encolar: un
/// reintento, una reconciliación o un doble toque llegan siempre al mismo id, y
/// el servidor (`sign-upload` v3) lo toma como clave de idempotencia.
String photoJobId(String reportLocalId, String relativePath) =>
    const Uuid().v5(_photoIdNamespace, '$reportLocalId/$relativePath');

/// Encola en el motor nuevo un reporte y sus fotos, en una sola escritura.
///
/// - El **reporte** es un trabajo de datos con id = clave local del borrador
///   (`client_local_id`: la clave de idempotencia que viaja al servidor).
/// - Cada **foto** es un trabajo del carril de fotos que espera a su reporte,
///   con id = [photoJobId]; el payload lleva la ruta **relativa** (D-27).
/// - La hora del reporte viaja en **UTC con zona** (D-19).
///
/// El reporte y las fotos entran juntos o no entra ninguno: si la app muere en
/// el medio no queda un reporte sin sus fotos. Repetir el encolado (doble toque,
/// reconciliación) deja los mismos trabajos.
///
/// **Foto sin archivo.** Al enviar un reporte nuevo, una foto cuyo archivo ya no
/// está (o está vacío) frena el envío con un [MissingPhotosFailure]: nunca se
/// omite en silencio ni se manda el reporte como si estuviera completo. El
/// piletero elige (decisión del orquestador, 21/12/2026): volver a sacarla, o
/// reenviar con [withoutPhotos] = esas rutas, y entonces la foto va declarada en
/// el reporte y un trabajo la **descarta con constancia** en el servidor («1 foto
/// no se pudo enviar»). Al **reparar** un envío perdido (`requireFiles: false`)
/// la foto se encola igual con 0 bytes: el subidor le pregunta al servidor si ya
/// la tiene (una confirmada que la limpieza borró queda hecha, mobile#152) y si
/// no, queda inválida y visible, y el reporte sale.
///
/// El archivo se mide en la carpeta de documentos **de hoy** (la ruta relativa
/// resuelta), no en la ruta absoluta vieja del borrador (D-27).
final class ReportJobEnqueuer {
  ReportJobEnqueuer({
    required JobStore? Function() jobStore,
    required PhotoPaths paths,
    Future<int?> Function(String absolutePath)? fileLength,
    DateTime Function()? now,
    LoggerPort logger = const NullLogger(),
  }) : _jobStore = jobStore,
       _paths = paths,
       _fileLength = fileLength ?? _realFileLength,
       _now = now ?? DateTime.now,
       _logger = logger;

  /// Se lee en cada llamada: el motor puede no haber arrancado todavía.
  final JobStore? Function() _jobStore;
  final PhotoPaths _paths;
  final Future<int?> Function(String absolutePath) _fileLength;
  final DateTime Function() _now;
  final LoggerPort _logger;

  static Future<int?> _realFileLength(String absolutePath) async {
    final file = File(absolutePath);
    if (!await file.exists()) return null;
    return file.length();
  }

  /// Guarda el reporte de [draft] y sus fotos a nombre de [ownerId].
  ///
  /// Nunca lanza: si no se pudo guardar, devuelve la falla y no queda nada a
  /// medias. El borrador no se toca (marcarlo como enviado es un paso aparte,
  /// que va **después** de esto).
  Future<Result<void, Failure>> enqueue(
    ReportDraftModel draft, {
    required String ownerId,
    bool requireFiles = true,
    Set<String> withoutPhotos = const {},
  }) async {
    final store = _jobStore();
    if (store == null) {
      _logger.error(
        'Reporte no encolado: el almacén del motor no arrancó',
        ctx: {'event': 'report_enqueue_no_store', 'reporteId': draft.localId},
      );
      return const Result.failure(
        UnexpectedFailure(message: reportNotQueuedMessage),
      );
    }

    try {
      final jobs = await _buildJobs(draft, ownerId, requireFiles, withoutPhotos);
      await store.enqueueAll(jobs);
      _logger.info(
        'Reporte encolado',
        ctx: {
          'event': 'report_enqueued',
          'reporteId': draft.localId,
          'fotos': jobs.length - 1,
        },
      );
      return const Result.success(null);
    } on _PhotoFilesMissing catch (missing) {
      _logger.warn(
        'Reporte no encolado: falta el archivo de una foto',
        ctx: {
          'event': 'report_enqueue_photo_missing',
          'reporteId': draft.localId,
          'fotos': missing.paths.length,
        },
      );
      return Result.failure(
        MissingPhotosFailure(
          message: reportPhotoMissingMessage,
          paths: missing.paths,
        ),
      );
    } on Object catch (error, stackTrace) {
      _logger.error(
        'Reporte no encolado: no se pudo armar o guardar',
        exception: error,
        stackTrace: stackTrace,
        ctx: {'event': 'report_enqueue_failed', 'reporteId': draft.localId},
      );
      return const Result.failure(
        UnexpectedFailure(message: reportNotQueuedMessage),
      );
    }
  }

  Future<List<NewJob>> _buildJobs(
    ReportDraftModel draft,
    String ownerId,
    bool requireFiles,
    Set<String> withoutPhotos,
  ) async {
    final createdAt = _now();
    final reportId = draft.localId;

    // Las fotos, sin repetidos y en el orden en que las sacó el piletero.
    final photos =
        <({
          String id,
          String relativePath,
          int bytes,
          bool discard,
          DateTime? capturedAt,
        })>[];
    final missing = <String>[];
    final seen = <String>{};
    for (final absolute in draft.fotosPaths) {
      if (!seen.add(absolute)) continue;
      final relative = await _relativePath(absolute);
      // En la carpeta de hoy: la ruta absoluta del borrador puede ser de otro
      // contenedor de iOS.
      final length = await _fileLength(await _paths.resolve(relative));
      final gone = length == null || length <= 0;
      // El piletero eligió enviar sin esta foto: va declarada y se descarta.
      final discard = gone && withoutPhotos.contains(absolute);
      if (requireFiles && gone && !discard) missing.add(absolute);
      photos.add((
        id: photoJobId(reportId, relative),
        relativePath: relative,
        bytes: length ?? 0,
        discard: discard,
        // Del nombre del archivo: sirve para medir cuánto tarda en subir
        // (SYNC-34); sin ella la medición cuenta desde el encolado.
        capturedAt: photoCapturedAtFromPath(relative, now: createdAt),
      ));
    }
    if (missing.isNotEmpty) throw _PhotoFilesMissing(missing);

    return [
      NewJob(
        id: reportId,
        type: JobType.report,
        ownerId: ownerId,
        createdAt: createdAt,
        group: reportId,
        payload: reportPayload(draft, [for (final p in photos) p.id]),
      ),
      for (final photo in photos)
        NewJob(
          id: photo.id,
          type: JobType.photo,
          ownerId: ownerId,
          createdAt: createdAt,
          dependsOn: [reportId],
          group: reportId,
          payload: (photo.discard
                  ? PhotoJobPayload.discarded(
                      photoId: photo.id,
                      reportLocalId: reportId,
                      relativePath: photo.relativePath,
                    )
                  : PhotoJobPayload.forCapturedFile(
                      photoId: photo.id,
                      reportLocalId: reportId,
                      relativePath: photo.relativePath,
                      bytes: photo.bytes,
                      capturedAt: photo.capturedAt,
                    ))
              .toJson(),
        ),
    ];
  }

  /// La ruta relativa a la carpeta de documentos de hoy. Los borradores guardan
  /// rutas absolutas; si el contenedor de iOS cambió de lugar desde que se sacó
  /// la foto, la ruta ya no cuelga de la carpeta de hoy, pero sigue terminando en
  /// `report_photos/<archivo>` (D-27).
  Future<String> _relativePath(String absolutePath) async {
    try {
      return await _paths.toRelative(absolutePath);
    } on ArgumentError {
      final parts = absolutePath.replaceAll(r'\', '/').split('/');
      if (parts.length >= 2 && parts[parts.length - 2] == 'report_photos') {
        return 'report_photos/${parts.last}';
      }
      rethrow;
    }
  }

  /// Los parámetros de `pileteria.submit_reporte_v2` con sus nombres. El
  /// transporte agrega `p_client_local_id` (el id del trabajo).
  static Map<String, Object?> reportPayload(
    ReportDraftModel draft,
    List<String> photoIds,
  ) {
    return {
      'p_piscina_id': int.tryParse(draft.piscinaId) ?? 0,
      'p_estado': _estadoPiscinaToString(draft.estadoPiscina),
      'p_observaciones': draft.observacionGeneral,
      // `timestamptz` en el servidor: con zona, para no correr la hora (D-19).
      'p_realizado_en': draft.fechaVisita.toUtc().toIso8601String(),
      'p_mediciones': [
        for (final m in draft.mediciones)
          // El tipo 6 (estado de la pileta) viaja en `p_estado`.
          if (m.medicionTipoId != 6)
            {
              'medicion_tipo_id': m.medicionTipoId,
              'valor_decimal': m.valorNumerico,
              'valor_entero': null,
              'valor_enum': m.valorEnum,
            },
      ],
      'p_tareas': [
        for (final t in draft.tareas) {'tarea_id': int.tryParse(t.tareaId) ?? 0},
      ],
      'p_items': [
        for (final p in draft.productos)
          {
            'item_id': int.tryParse(p.productoId) ?? 0,
            'cantidad': p.cantidad,
            'marca_snapshot': null,
          },
      ],
      'p_fotos': photoIds,
    };
  }

  static String _estadoPiscinaToString(int? estado) {
    return switch (estado) {
      0 => 'muy_malo',
      1 => 'malo',
      2 => 'regular',
      3 => 'bueno',
      4 => 'excelente',
      _ => 'regular',
    };
  }
}

/// Los archivos de una o más fotos del borrador no están o están vacíos.
final class _PhotoFilesMissing implements Exception {
  const _PhotoFilesMissing(this.paths);

  final List<String> paths;
}
