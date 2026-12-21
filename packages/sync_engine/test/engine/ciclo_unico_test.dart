// T-12: dos disparadores a la vez producen un solo ciclo, y uno más al
// terminar. Nunca dos ciclos al mismo tiempo, sea quien sea el que los pida.

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

import 'rig.dart';

/// Un transporte que cuenta cuántos envíos hay en el aire a la vez.
final class _CountingTransport implements JobTransport {
  int inAir = 0;
  int maxInAir = 0;
  final List<String> sent = [];

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    inAir++;
    if (inAir > maxInAir) maxInAir = inAir;
    sent.add(job.id);
    // Cede el turno varias veces: así, si hubiera dos ciclos, se pisarían.
    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    inAir--;
    return const JobDone();
  }
}

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  test('dos disparadores en el mismo instante: un ciclo, y uno más al '
      'terminar', () async {
    await rig.enqueue('r1');
    rig.transport.hold('r1');

    // Vuelve la red y se abre la app en el mismo turno.
    rig.triggers
      ..fire(SyncTriggerReason.networkRestored)
      ..fire(SyncTriggerReason.appResumed);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(await rig.withState(JobState.inFlight), hasLength(1));
    expect(rig.transport.sendsOf('r1'), 1, reason: 'un solo ciclo en marcha');

    // Algo entra mientras el ciclo está ocupado: lo agarra el ciclo de más.
    await rig.enqueue('r2');
    rig.transport.release('r1');
    await rig.settle();

    expect(rig.transport.sent.map((j) => j.id), ['r1', 'r2']);
    expect(await rig.withState(JobState.inFlight), isEmpty);
    expect(await rig.withState(JobState.pending), isEmpty);
  });

  test('cien disparos seguidos nunca dejan dos envíos en el aire', () async {
    final store = InMemoryJobStore();
    final clock = FakeClock();
    final session = FakeSession(kUser);
    final triggers = InMemorySyncTriggers();
    final transport = _CountingTransport();
    final engine = SyncEngine(
      store: store,
      transport: transport,
      session: session,
      clock: clock,
      triggers: triggers,
    );
    for (var i = 0; i < 6; i++) {
      await store.enqueue(
        NewJob(
          id: 'r$i',
          type: JobType.report,
          ownerId: kUser,
          createdAt: clock.now(),
        ),
      );
    }
    const reasons = SyncTriggerReason.values;

    for (var i = 0; i < 100; i++) {
      triggers.fire(reasons[i % reasons.length]);
      if (i % 7 == 0) unawaited(engine.syncNow());
      if (i % 11 == 0) await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(Duration.zero);
    await engine.flush();
    clock.advance(const Duration(seconds: 30));
    await engine.settled;

    expect(transport.maxInAir, 1);
    expect(
      transport.sent.toSet(),
      hasLength(transport.sent.length),
      reason: 'ningún trabajo salió dos veces',
    );
    expect(transport.sent, hasLength(6));
    await engine.dispose();
    triggers.dispose();
    session.dispose();
  });

  test('«Sincronizar ahora» dos veces seguidas: dos ciclos, uno detrás del '
      'otro', () async {
    await rig.enqueue('r1');
    rig.transport.hold('r1');
    final first = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);
    final second = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);

    expect(rig.transport.sendsOf('r1'), 1);
    rig.transport.release('r1');
    final outcomes = await Future.wait([first, second]);

    expect(outcomes.every((o) => !o.skipped), isTrue);
    expect(outcomes.map((o) => o.sent).reduce((a, b) => a + b), 1);
  });

  test('un disparo con el motor apagado no hace nada', () async {
    await rig.enqueue('r1');
    await rig.engine.dispose();

    rig.triggers.fire(SyncTriggerReason.appResumed);
    await rig.settle();

    expect(rig.transport.sent, isEmpty);
  });
}
