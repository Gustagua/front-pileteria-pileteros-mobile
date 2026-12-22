// lib/infra/sync/pending_uploads/storage_pending_uploads_reader.dart
//
// Cuenta los reportes y las fotos que el piletero todavía no logró enviar
// (SYNC-27). Mira solo el almacén del motor: todo reporte, foto, producto o
// visita pendiente es un trabajo del motor, con su dueño. Las colas viejas se
// retiraron (SYNC-40, mobile#44) y no se leen más. Una visita cuenta una vez
// aunque tenga entrada y salida pendientes.

import 'package:sync_engine/sync_engine.dart';

import '../../../domain/services/pending_uploads.dart';

/// Lee lo pendiente de las colas del teléfono.
///
/// Recibe de dónde leer como funciones, así se prueba sin Hive ni plataforma.
/// Un almacén que no se pueda leer hace **lanzar** a [read]: una cola ilegible
/// nunca cuenta como vacía.
class StoragePendingUploadsReader implements PendingUploadsReader {
  StoragePendingUploadsReader({
    required JobStore? Function() jobStore,
    required String? Function() currentUserId,
  })  : _jobStore = jobStore,
        _currentUserId = currentUserId;

  final JobStore? Function() _jobStore;
  final String? Function() _currentUserId;

  @override
  Future<PendingUploads> read() => _readEngine();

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
