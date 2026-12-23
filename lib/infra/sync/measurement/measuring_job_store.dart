// lib/infra/sync/measurement/measuring_job_store.dart
//
// Anota las mediciones de SYNC-34 en el único lugar por el que pasa todo lo
// que el motor confirma o rechaza: el almacén. Así el motor y los transportes
// no saben que se mide.

import 'package:sync_engine/sync_engine.dart';

import 'sync_measurement_recorder.dart';

/// [JobStore] que delega todo en [inner] y avisa a [recorder] cuando un
/// trabajo pasa a `done` o a `invalid`. Medir nunca cambia ni demora lo que
/// hace el almacén: [SyncMeasurementRecorder] no lanza.
final class MeasuringJobStore implements JobStore {
  MeasuringJobStore({
    required JobStore inner,
    required SyncMeasurementRecorder recorder,
  }) : _inner = inner,
       _recorder = recorder;

  final JobStore _inner;
  final SyncMeasurementRecorder _recorder;

  @override
  Future<SyncJob> markDone(
    String id, {
    required DateTime at,
    Map<String, Object?>? result,
  }) async {
    final job = await _inner.markDone(id, at: at, result: result);
    _recorder.photoConfirmed(job);
    return job;
  }

  @override
  Future<SyncJob> markInvalid(String id, {required JobError error}) async {
    final job = await _inner.markInvalid(id, error: error);
    _recorder.jobInvalid(job);
    return job;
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
