// lib/infra/sync/runtime/enqueue_notifying_job_store.dart
//
// «Encolar algo nuevo» es un disparador del motor (SYNC-22, mobile#65), pero el
// almacén no sabe nada de disparadores. Este envoltorio avisa después de cada
// encolado que salió bien; el motor agrupa la ráfaga con su espera de 2 s.

import 'package:sync_engine/sync_engine.dart';

/// [JobStore] que delega todo en [inner] y dispara
/// [SyncTriggerReason.jobEnqueued] cuando un `enqueue` o un `enqueueAll` se
/// guardó. Un encolado que falla (id inválido, dependencia desconocida) no
/// dispara nada: no hay trabajo nuevo que subir.
///
/// Quien encola trabajos (visitas, productos, reportes y fotos) tiene que usar
/// este almacén y no el de adentro, o el trabajo espera al próximo disparo.
/// `requeue` no dispara: reintentar lo fallido lo pide la pantalla con
/// «Sincronizar ahora».
final class EnqueueNotifyingJobStore implements JobStore {
  EnqueueNotifyingJobStore({
    required JobStore inner,
    required SyncTriggerPort triggers,
  }) : _inner = inner,
       _triggers = triggers;

  final JobStore _inner;
  final SyncTriggerPort _triggers;

  @override
  Future<SyncJob> enqueue(NewJob job) async {
    final stored = await _inner.enqueue(job);
    _triggers.fire(SyncTriggerReason.jobEnqueued);
    return stored;
  }

  @override
  Future<List<SyncJob>> enqueueAll(List<NewJob> jobs) async {
    final stored = await _inner.enqueueAll(jobs);
    if (stored.isNotEmpty) _triggers.fire(SyncTriggerReason.jobEnqueued);
    return stored;
  }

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
  Future<List<String>> discard(String id) => _inner.discard(id);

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
