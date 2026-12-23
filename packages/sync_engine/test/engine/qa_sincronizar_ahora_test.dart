// QA de «Sincronizar ahora» (front-pileteria-pileteros-mobile#94): casos límite
// del disparo manual que no cubre `sincronizar_ahora_test.dart`: falla del
// almacén a mitad del ciclo, toques superpuestos, muchos toques seguidos, muchos
// trabajos en espera y el 429 que llega en medio de un manual.

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

import 'rig.dart';

JobRetry _retry([String code = 'http_503']) =>
    JobRetry(error: JobError(code: code));

/// Un almacén que falla una vez al tomar trabajos con `ignoreWaits` y delega
/// todo lo demás.
final class _FlakyClaimStore implements JobStore {
  _FlakyClaimStore(this._inner);

  final InMemoryJobStore _inner;
  bool failNextClaim = false;

  @override
  Future<List<SyncJob>> claimReady({
    required String ownerId,
    required DateTime now,
    JobLane? lane,
    int limit = 1,
    bool ignoreWaits = false,
    Set<String> exceptIds = const {},
  }) async {
    if (failNextClaim && ignoreWaits) {
      failNextClaim = false;
      throw StateError('disco lleno');
    }
    return _inner.claimReady(
      ownerId: ownerId,
      now: now,
      lane: lane,
      limit: limit,
      ignoreWaits: ignoreWaits,
      exceptIds: exceptIds,
    );
  }

  @override
  Future<List<String>> discard(String id) => _inner.discard(id);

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

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  Future<SyncJob> job(String id) async => (await rig.store.get(id))!;

  group('QA #94 · falla a mitad de la acción', () {
    test('si el almacén revienta en un manual, el siguiente manual anda y '
        'nada queda en vuelo', () async {
      final clock = FakeClock();
      final store = InMemoryJobStore();
      final flaky = _FlakyClaimStore(store);
      final session = FakeSession(kUser);
      final transport = FakeJobTransport();
      final progress = InMemorySyncProgress();
      final engine = SyncEngine(
        store: flaky,
        transport: transport,
        session: session,
        clock: clock,
        progress: progress,
      );
      addTearDown(() async {
        await engine.dispose();
        progress.dispose();
        session.dispose();
      });
      await store.enqueue(
        NewJob(
          id: 'a',
          type: JobType.report,
          ownerId: kUser,
          createdAt: clock.now(),
        ),
      );
      transport.script('a', [_retry()]);
      await engine.syncNow();

      flaky.failNextClaim = true;
      await expectLater(engine.syncNow(), throwsStateError);

      // El botón no queda trabado: el próximo toque manda el trabajo.
      final outcome = await engine.syncNow();
      expect(outcome.sent, 1);
      expect((await store.get('a'))!.state, JobState.done);
      expect(progress.latest!.phase, isNot(SyncPhase.syncing));
    });
  });

  group('QA #94 · acciones superpuestas', () {
    test('tres toques a la vez no hacen más de dos ciclos y no pierden el '
        'trabajo', () async {
      await rig.enqueue('a');
      rig.transport.script('a', List.generate(10, (_) => _retry()));
      await rig.engine.syncNow();
      expect(rig.transport.sendsOf('a'), 1);

      rig.transport.hold('a');
      final f1 = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      final f2 = rig.engine.syncNow();
      final f3 = rig.engine.syncNow();
      rig.transport.release('a');
      await Future.wait([f1, f2, f3]);
      await rig.settle();

      // 1 inicial + el ciclo en curso + uno propio de los toques que esperaron.
      expect(rig.transport.sendsOf('a'), lessThanOrEqualTo(4));
      expect((await job('a')).state, JobState.pending);
      expect((await job('a')).nextAttemptAt, isNotNull);
    });

    test('un manual en medio de otro ciclo que ya sacó el trabajo no lo manda '
        'dos veces a la vez', () async {
      await rig.enqueue('a');
      rig.transport.hold('a');
      final f1 = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      final f2 = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      expect(rig.transport.sendsOf('a'), 1, reason: 'en vuelo una sola vez');
      rig.transport.release('a');
      await Future.wait([f1, f2]);

      expect(rig.transport.sendsOf('a'), 1);
      expect((await job('a')).state, JobState.done);
    });
  });

  group('QA #94 · reintentos y reentrada', () {
    test('diez manuales seguidos: un intento por toque y la espera no pasa '
        'del tope', () async {
      await rig.enqueue('a');
      rig.transport.script('a', List.generate(30, (_) => _retry()));
      for (var i = 0; i < 10; i++) {
        await rig.engine.syncNow();
      }

      final a = await job('a');
      expect(rig.transport.sendsOf('a'), 10);
      expect(a.attempts, 10);
      expect(
        a.nextAttemptAt!.difference(rig.clock.now()),
        lessThanOrEqualTo(const Duration(minutes: 5)),
      );
    });

    test('un manual después de un manual que cortó por falta de red: sigue '
        'intentando una vez por toque', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      rig.transport.script('a', [
        const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
        const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
      ]);
      await rig.engine.syncNow();
      expect(rig.transport.sendsOf('a'), 1);
      expect(rig.transport.sendsOf('b'), 0, reason: 'sin red corta el ciclo');

      await rig.engine.syncNow();
      expect(rig.transport.sendsOf('a'), 2);

      await rig.engine.syncNow();
      expect(await rig.stateOf('a'), JobState.done);
      expect(await rig.stateOf('b'), JobState.done);
    });
  });

  group('QA #94 · datos límite', () {
    test('cincuenta trabajos en espera: el manual manda cada uno una sola '
        'vez por ciclo', () async {
      for (var i = 0; i < 50; i++) {
        await rig.enqueue('j$i');
      }
      rig.transport.respondWith((_) => _retry());
      await rig.engine.syncNow();
      expect(rig.transport.sent.length, 50);
      rig.transport.sent.clear();

      final outcome = await rig.engine.syncNow();

      expect(rig.transport.sent.length, 50);
      expect(rig.transport.sent.map((j) => j.id).toSet().length, 50);
      expect(outcome.retried, 50);
    });

    test('sin trabajos en espera el manual no inventa envíos', () async {
      final outcome = await rig.engine.syncNow();
      expect(outcome.sent, 0);
      expect(rig.transport.sent, isEmpty);
    });
  });

  group('QA #94 · el 429 que llega en medio de un manual', () {
    test('frena lo que quedaba (incluido lo que esperaba por un 503) y el '
        'aviso dice hasta cuándo', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      await rig.enqueue('c');
      rig.transport
        ..script('a', [_retry()])
        ..script('b', [_retry()]);
      await rig.engine.syncNow(); // a y b esperan por un 503; c sale
      rig.transport
        ..script('a', [const JobThrottled(retryAfter: Duration(seconds: 20))])
        ..script('b', [const JobDone()]);

      final outcome = await rig.engine.syncNow();

      expect(outcome.throttledUntil, isNotNull);
      expect(
        rig.transport.sendsOf('b'),
        1,
        reason: 'b no se intentó en el 429',
      );
      expect(rig.progress.latest!.phase, SyncPhase.waiting);
      expect(
        rig.progress.latest!.waitingUntil!.difference(rig.clock.now()),
        const Duration(seconds: 20),
      );
    });

    test('al vencer el 429 el disparo automático sigue respetando la espera '
        'del 503, y el manual la salta', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      rig.transport
        ..script('a', [_retry()])
        ..script('b', [const JobThrottled(retryAfter: Duration(seconds: 10))]);
      await rig.engine.syncNow();
      await rig.advance(const Duration(seconds: 11));
      expect(rig.transport.sendsOf('a'), 1);
      expect(rig.progress.latest!.waitingUntil, isNull);

      await rig.engine.syncNow();

      expect(await rig.stateOf('a'), JobState.done);
      expect(await rig.stateOf('b'), JobState.done);
    });

    test('un 429 con Retry-After de una hora se recorta al tope y la cuenta '
        'nunca pasa de 60 s', () async {
      await rig.enqueue('a');
      rig.transport.script('a', [
        const JobThrottled(retryAfter: Duration(hours: 1)),
      ]);
      await rig.engine.syncNow();

      final left = rig.progress.latest!.waitingUntil!.difference(
        rig.clock.now(),
      );
      expect(left, lessThanOrEqualTo(const Duration(seconds: 60)));
    });
  });
}
