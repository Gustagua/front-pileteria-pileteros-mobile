// lib/infra/sync/pending_uploads/storage_pending_uploads_reader.dart
//
// Cuenta los reportes y las fotos que el piletero todavía no logró enviar
// (SYNC-27). Mira el almacén del motor nuevo y, mientras alguien se la pase, la
// cola vieja de reportes. Desde el cambio de vía de reportes y fotos (SYNC-26,
// mobile#42) la cola vieja no se escribe más ni se lee en la app: todo reporte
// pendiente es un trabajo del motor, con su dueño.
//
// Los productos agregados y las visitas se cuentan desde que salen por el motor
// nuevo (SYNC-25 y SYNC-24, mobile#33 y #34; decisión del orquestador,
// 21/12/2026). Su cola vieja ya no se lee: copiada en el proceso principal,
// quedaba atrasada respecto de la tarea de fondo (D-03) y contarla bloqueaba
// el cierre de sesión por envíos que ya salieron. Una visita cuenta una vez
// aunque tenga entrada y salida pendientes.

import 'package:sync_engine/sync_engine.dart';

import '../../../domain/services/pending_uploads.dart';
import '../queue/models/report_queue_item.dart';
import '../queue/queue_status.dart';

/// Lee lo pendiente de las colas del teléfono.
///
/// Recibe de dónde leer como funciones, así se prueba sin Hive ni plataforma.
/// Cualquier cola que no se pueda leer hace **lanzar** a [read]: una cola
/// ilegible nunca cuenta como vacía.
class StoragePendingUploadsReader implements PendingUploadsReader {
  StoragePendingUploadsReader({
    required JobStore? Function() jobStore,
    required String? Function() currentUserId,
    Future<Iterable<ReportQueueItem>> Function()? legacyReports,
  })  : _legacyReports = legacyReports,
        _jobStore = jobStore,
        _currentUserId = currentUserId;

  final Future<Iterable<ReportQueueItem>> Function()? _legacyReports;
  final JobStore? Function() _jobStore;
  final String? Function() _currentUserId;

  @override
  Future<PendingUploads> read() async {
    final legacy = await _readLegacy();
    final engine = await _readEngine();
    return legacy + engine;
  }

  Future<PendingUploads> _readLegacy() async {
    final legacyReports = _legacyReports;
    if (legacyReports == null) return const PendingUploads();
    var reports = 0;
    var photos = 0;
    var needAttention = 0;

    for (final item in await legacyReports()) {
      if (item.status == QueueStatus.completed) continue;
      reports++;
      photos += _photosLeft(item);
      if (item.status == QueueStatus.failed) needAttention++;
    }
    return PendingUploads(
      reports: reports,
      photos: photos,
      needAttention: needAttention,
    );
  }

  /// Fotos del reporte que todavía no subieron: las de la lista menos las ya
  /// subidas y las que no tienen archivo (esas no hay nada que esperar).
  int _photosLeft(ReportQueueItem item) {
    final left =
        item.imagePaths.length -
        item.imageUrls.length -
        item.missingPhotoPaths.length;
    return left < 0 ? 0 : left;
  }

  Future<PendingUploads> _readEngine() async {
    final store = _jobStore();
    if (store == null) return const PendingUploads();

    // Sin usuario conocido no se sabe de quién es cada trabajo: se cuenta todo
    // lo que no terminó (ante la duda, se bloquea).
    final owner = _currentUserId();
    var reports = 0;
    var photos = 0;
    var products = 0;
    var needAttention = 0;
    final visits = <String>{};
    final visitsNeedingAttention = <String>{};

    for (final state in const [
      JobState.pending,
      JobState.inFlight,
      JobState.invalid,
    ]) {
      final jobs = await store.list(state: state, ownerId: owner);
      for (final job in jobs) {
        final stuck = state == JobState.invalid;
        switch (job.type) {
          case JobType.report:
            reports++;
            if (stuck) needAttention++;
          case JobType.photo:
            photos++;
            if (stuck) needAttention++;
          case JobType.product:
            products++;
            if (stuck) needAttention++;
          case JobType.visitEntry:
          case JobType.visitExit:
            final visit = job.group ?? job.id;
            visits.add(visit);
            if (stuck) visitsNeedingAttention.add(visit);
        }
      }
    }
    return PendingUploads(
      reports: reports,
      photos: photos,
      products: products,
      visits: visits.length,
      needAttention: needAttention + visitsNeedingAttention.length,
    );
  }
}
