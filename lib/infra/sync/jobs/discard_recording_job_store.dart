// lib/infra/sync/jobs/discard_recording_job_store.dart
//
// Deja constancia de que el piletero descartó un reporte (SYNC-26, mobile#42).
//
// La reconciliación del arranque vuelve a encolar el reporte de un borrador
// `complete` cuyo trabajo falta en el almacén (T-09). Si el trabajo falta
// porque el piletero lo descartó, no se tiene que volver a encolar. Descartar
// puede llegar por más de un camino (la pantalla «Sincronización», «Cancelar»
// en Ajustes), así que la constancia se escribe en el almacén que usa el motor
// y no en cada pantalla.

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

/// [JobStore] que delega todo en [inner] y, cuando un `discard` borró el
/// trabajo de un **reporte**, avisa con [onReportDiscarded] el id del reporte.
///
/// La constancia se escribe **después** de borrar: si falla, el reporte se
/// vuelve a encolar en el próximo arranque (se prefiere un envío de más a uno
/// perdido) y el fallo queda en el log.
final class DiscardRecordingJobStore implements JobStore {
  DiscardRecordingJobStore({
    required JobStore inner,
    required Future<void> Function(String reportLocalId) onReportDiscarded,
    LoggerPort logger = const NullLogger(),
  }) : _inner = inner,
       _onReportDiscarded = onReportDiscarded,
       _logger = logger;

  final JobStore _inner;
  final Future<void> Function(String reportLocalId) _onReportDiscarded;
  final LoggerPort _logger;

  @override
  Future<List<String>> discard(String id) async {
    final job = await _inner.get(id);
    final deleted = await _inner.discard(id);
    if (job != null && job.type == JobType.report && deleted.contains(id)) {
      try {
        await _onReportDiscarded(id);
      } on Object catch (error) {
        _logger.warn(
          'No se pudo dejar constancia del reporte descartado',
          ctx: {
            'event': 'report_discard_marker_failed',
            'reporteId': id,
            'error': error.toString(),
          },
        );
      }
    }
    return deleted;
  }

  @override
  Future<SyncJob> enqueue(NewJob job) => _inner.enqueue(job);

  @override
  Future<List<SyncJob>> enqueueAll(List<NewJob> jobs) =>
      _inner.enqueueAll(jobs);

  @override
  Future<SyncJob?> get(String id) => _inner.get(id);

  @override
  Future<List<SyncJob>> list({
    JobState? state,
    String? ownerId,
    String? group,
    JobLane? lane,
  }) => _inner.list(state: state, ownerId: ownerId, group: group, lane: lane);

  @override
  Future<List<SyncJob>> claimReady({
    required String ownerId,
    required DateTime now,
    JobLane? lane,
    int limit = 1,
    bool ignoreWaits = false,
    Set<String> exceptIds = const {},
  }) => _inner.claimReady(
    ownerId: ownerId,
    now: now,
    lane: lane,
    limit: limit,
    ignoreWaits: ignoreWaits,
    exceptIds: exceptIds,
  );

  @override
  Future<SyncJob> markDone(
    String id, {
    required DateTime at,
    Map<String, Object?>? result,
  }) => _inner.markDone(id, at: at, result: result);

  @override
  Future<SyncJob> markPending(
    String id, {
    DateTime? nextAttemptAt,
    JobError? error,
    bool countAttempt = true,
  }) => _inner.markPending(
    id,
    nextAttemptAt: nextAttemptAt,
    error: error,
    countAttempt: countAttempt,
  );

  @override
  Future<SyncJob> markInvalid(String id, {required JobError error}) =>
      _inner.markInvalid(id, error: error);

  @override
  Future<SyncJob> requeue(String id) => _inner.requeue(id);

  @override
  Future<int> clampWaits({required DateTime now, required Duration atMost}) =>
      _inner.clampWaits(now: now, atMost: atMost);

  @override
  Future<int> recoverInFlight({required DateTime now, Duration? olderThan}) =>
      _inner.recoverInFlight(now: now, olderThan: olderThan);

  @override
  Future<int> purgeDone({
    required DateTime before,
    Set<String> keep = const {},
  }) => _inner.purgeDone(before: before, keep: keep);
}
