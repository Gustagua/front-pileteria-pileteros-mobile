// test/presentation/features/sync/fake_sync_engine.dart
//
// «Motor falso» de la pantalla «Sincronización» (SYNC-32): la cola en memoria y
// los avisos en memoria del paquete `sync_engine`, más unas acciones que
// registran lo que se les pidió y se pueden frenar o hacer fallar.

import 'dart:async';

import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

class FakeSyncActions implements SyncActions {
  FakeSyncActions(this._rig);

  final SyncRig _rig;

  /// Lo pedido, en orden: `retry:<id>`, `discard:<id>`, `export:<id>`…
  final List<String> calls = [];

  /// Si no es `null`, la próxima acción espera a que se complete.
  Completer<void>? gate;

  /// Si no es `null`, la próxima acción lanza esto.
  Object? failNext;

  /// Lo que devuelve `retakePhoto`.
  bool retakeResult = true;

  /// Lo que dice `discard` sobre la foto original.
  bool originalStays = false;

  Future<void> _enter(String call) async {
    calls.add(call);
    final held = gate;
    if (held != null) {
      gate = null;
      await held.future;
    }
    final error = failNext;
    if (error != null) {
      failNext = null;
      throw error;
    }
  }

  @override
  Future<void> syncNow() => _enter('syncNow');

  @override
  Future<void> retry(String jobId) async {
    await _enter('retry:$jobId');
    await _rig.store.requeue(jobId);
  }

  @override
  Future<DiscardReport> discard(String jobId) async {
    await _enter('discard:$jobId');
    return DiscardReport(
      await _rig.store.discard(jobId),
      originalStays: originalStays,
    );
  }

  @override
  Future<void> export(String jobId) => _enter('export:$jobId');

  @override
  Future<bool> retakePhoto(String jobId) async {
    await _enter('retake:$jobId');
    return retakeResult;
  }
}

class SyncRig {
  SyncRig({this.ownerId = 'u1'});

  final String ownerId;
  final InMemoryJobStore store = InMemoryJobStore();
  final InMemorySyncProgress progress = InMemorySyncProgress();
  late final FakeSyncActions actions = FakeSyncActions(this);

  static final DateTime now = DateTime.utc(2026, 12, 20, 15);

  SyncStatusController controller({
    String? Function(SyncGroupKind kind, List<SyncJob> jobs)? groupTitle,
    JobStore? store,
  }) => SyncStatusController(
    store: store ?? this.store,
    progress: progress,
    actions: actions,
    ownerId: ownerId,
    groupTitle: groupTitle,
  );

  /// Un reporte con [photos] fotos (que dependen de él) y [products] productos.
  /// Los ids son `<id>`, `<id>-f1…` y `<id>-p1…`.
  Future<void> enqueueReport(
    String id, {
    int photos = 0,
    int products = 0,
    DateTime? at,
    String? owner,
  }) async {
    final createdAt = at ?? now;
    final who = owner ?? ownerId;
    await store.enqueueAll([
      NewJob(
        id: id,
        type: JobType.report,
        ownerId: who,
        createdAt: createdAt,
        group: id,
      ),
      for (var i = 1; i <= photos; i++)
        NewJob(
          id: '$id-f$i',
          type: JobType.photo,
          ownerId: who,
          createdAt: createdAt,
          group: id,
          dependsOn: [id],
          payload: {'bytes': 4 * 1024 * 1024},
        ),
      for (var i = 1; i <= products; i++)
        NewJob(
          id: '$id-p$i',
          type: JobType.product,
          ownerId: who,
          createdAt: createdAt,
          group: id,
          dependsOn: [id],
        ),
    ]);
  }

  /// Una visita: entrada y salida.
  Future<void> enqueueVisit(String id, {DateTime? at}) async {
    final createdAt = at ?? now;
    await store.enqueueAll([
      NewJob(
        id: '$id-in',
        type: JobType.visitEntry,
        ownerId: ownerId,
        createdAt: createdAt,
        group: id,
      ),
      NewJob(
        id: '$id-out',
        type: JobType.visitExit,
        ownerId: ownerId,
        createdAt: createdAt,
        group: id,
        dependsOn: ['$id-in'],
      ),
    ]);
  }

  /// Da por hechos los trabajos [ids], en orden de secuencia.
  Future<void> markDone(List<String> ids) async {
    for (final id in ids) {
      await _toInFlight(id);
      await store.markDone(id, at: now);
    }
  }

  /// Deja [id] inválido con [code] (los que van antes y hacen falta, hechos).
  Future<void> makeInvalid(
    String id,
    String code, {
    String message = '',
  }) async {
    await _toInFlight(id);
    await store.markInvalid(
      id,
      error: JobError(code: code, message: message),
    );
  }

  /// Deja [id] pendiente con un intento fallido anotado.
  Future<void> failOnce(String id, String code) async {
    await _toInFlight(id);
    await store.markPending(id, error: JobError(code: code));
  }

  Future<void> _toInFlight(String id) async {
    for (var guard = 0; guard < 500; guard++) {
      final claimed = await store.claimReady(
        ownerId: ownerId,
        now: now.add(const Duration(days: 1)),
        limit: 1,
      );
      if (claimed.isEmpty) {
        throw StateError('$id no se puede tomar');
      }
      if (claimed.single.id == id) return;
      await store.markDone(claimed.single.id, at: now);
    }
    throw StateError('$id no apareció');
  }

  void publish(SyncProgress value) => progress.publish(value);
}

/// Una cola que falla al leer cuando se le pide.
class FlakyJobStore implements JobStore {
  FlakyJobStore(this.inner);

  final JobStore inner;
  bool failList = false;
  Completer<void>? listGate;

  @override
  Future<List<SyncJob>> list({
    JobState? state,
    String? ownerId,
    String? group,
    JobLane? lane,
  }) async {
    final gate = listGate;
    if (gate != null) await gate.future;
    if (failList) throw StateError('no se pudo leer');
    return inner.list(state: state, ownerId: ownerId, group: group, lane: lane);
  }

  @override
  Future<SyncJob> enqueue(NewJob job) => inner.enqueue(job);

  @override
  Future<List<SyncJob>> enqueueAll(List<NewJob> jobs) => inner.enqueueAll(jobs);

  @override
  Future<SyncJob?> get(String id) => inner.get(id);

  @override
  Future<List<SyncJob>> claimReady({
    required String ownerId,
    required DateTime now,
    JobLane? lane,
    int limit = 1,
    bool ignoreWaits = false,
    Set<String> exceptIds = const {},
  }) => inner.claimReady(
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
  }) => inner.markDone(id, at: at, result: result);

  @override
  Future<SyncJob> markPending(
    String id, {
    DateTime? nextAttemptAt,
    JobError? error,
    bool countAttempt = true,
  }) => inner.markPending(
    id,
    nextAttemptAt: nextAttemptAt,
    error: error,
    countAttempt: countAttempt,
  );

  @override
  Future<SyncJob> markInvalid(String id, {required JobError error}) =>
      inner.markInvalid(id, error: error);

  @override
  Future<SyncJob> requeue(String id) => inner.requeue(id);

  @override
  Future<List<String>> discard(String id) => inner.discard(id);

  @override
  Future<int> recoverInFlight({required DateTime now, Duration? olderThan}) =>
      inner.recoverInFlight(now: now, olderThan: olderThan);

  @override
  Future<int> clampWaits({required DateTime now, required Duration atMost}) =>
      inner.clampWaits(now: now, atMost: atMost);

  @override
  Future<int> purgeDone({
    required DateTime before,
    Set<String> keep = const {},
  }) => inner.purgeDone(before: before, keep: keep);
}
