// Qué pasa con lo que estaba en vuelo cuando la app se muere (portado de
// Colportores: reinicio_test).
//
// El piletero cierra la app, se queda sin batería o Android mata el proceso a
// mitad de un envío: los trabajos que el ciclo había pasado a `inFlight`
// quedan así en la cola, y el arranque siguiente no puede ignorarlos.

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

import 'rig.dart';

/// Un transporte que se cae de una forma que el motor no espera: no un
/// resultado clasificado, sino cualquier otra cosa. Es lo que hace un adaptador
/// con un bug.
class _BrokenTransport implements JobTransport {
  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async =>
      throw StateError('el adaptador explotó');
}

void main() {
  test(
    'un error inesperado del transporte no deja trabajos colgados',
    () async {
      final store = InMemoryJobStore();
      final session = FakeSession(kUser);
      final engine = SyncEngine(
        store: store,
        transport: _BrokenTransport(),
        session: session,
        clock: FakeClock(),
      );
      await store.enqueue(
        NewJob(
          id: 'r1',
          type: JobType.report,
          ownerId: kUser,
          createdAt: DateTime.utc(2026),
        ),
      );

      await expectLater(engine.syncNow(), throwsStateError);

      expect(
        await store.list(state: JobState.inFlight),
        isEmpty,
        reason:
            'un trabajo en vuelo que nadie reclama es un reporte que no '
            'sube nunca',
      );
      final job = (await store.get('r1'))!;
      expect(job.state, JobState.pending);
      expect(job.attempts, 0, reason: 'un bug del adaptador no es un intento');
      await engine.dispose();
      session.dispose();
    },
  );

  test(
    'un error inesperado en un ciclo que arrancó solo llega a onError',
    () async {
      final errors = <Object>[];
      final store = InMemoryJobStore();
      final triggers = InMemorySyncTriggers();
      final engine = SyncEngine(
        store: store,
        transport: _BrokenTransport(),
        session: FakeSession(kUser),
        clock: FakeClock(),
        triggers: triggers,
        onError: (error, _) => errors.add(error),
      );
      await store.enqueue(
        NewJob(
          id: 'r1',
          type: JobType.report,
          ownerId: kUser,
          createdAt: DateTime.utc(2026),
        ),
      );

      triggers.fire(SyncTriggerReason.appStarted);
      await Future<void>.delayed(Duration.zero);
      await engine.settled;

      expect(errors, hasLength(1));
      expect(errors.single, isA<StateError>());
      expect((await store.get('r1'))!.state, JobState.pending);
      await engine.dispose();
      triggers.dispose();
    },
  );

  test('la app arranca y recupera lo que quedó en vuelo', () async {
    // La cola sobrevive al proceso; el motor no. Se simula reusando el almacén
    // con un motor nuevo.
    final store = InMemoryJobStore();
    final clock = FakeClock();
    final first = EngineRig(store: store, clock: clock);
    await first.enqueue('r1');

    // Se muere justo después de tomarlo: el trabajo queda `inFlight`, que es
    // como lo encuentra el arranque siguiente.
    await store.claimReady(ownerId: kUser, now: clock.now());
    expect(await first.stateOf('r1'), JobState.inFlight);
    await first.dispose();

    // El piletero vuelve a abrir la app un rato después. Un motor nuevo: nada
    // puede estar en vuelo de verdad, aunque haya pasado menos que el lease.
    clock.advance(const Duration(seconds: 30));
    final second = EngineRig(store: store, clock: clock);

    final outcome = await second.engine.syncNow();

    expect(
      await second.stateOf('r1'),
      JobState.done,
      reason:
          'lo que quedó en vuelo vuelve a la cola en el arranque '
          'siguiente, o se pierde para siempre',
    );
    expect(outcome.sent, 1);
    expect(second.transport.sendsOf('r1'), 1);
    await second.dispose();
  });

  test(
    'reclamar no duplica: reenviar lo que el servidor ya tenía es éxito',
    () async {
      final store = InMemoryJobStore();
      final clock = FakeClock();
      final rig = EngineRig(store: store, clock: clock);
      await rig.enqueue('r1');
      // El envío llegó y se aplicó, pero la app murió antes de marcarlo hecho:
      // al reenviar, el servidor contesta «ya estaba».
      await store.claimReady(ownerId: kUser, now: clock.now());
      rig.transport.script('r1', [const JobDone(alreadyExisted: true)]);

      await rig.engine.syncNow();

      expect(await rig.stateOf('r1'), JobState.done);
      expect(rig.transport.sendsOf('r1'), 1, reason: 'un reporte, no dos');
      await rig.dispose();
    },
  );

  test(
    'un trabajo recién tomado no se reclama: puede estar viajando',
    () async {
      final rig = EngineRig();
      // El primer ciclo (vacío) hace la recuperación de arranque.
      await rig.engine.syncNow();
      await rig.enqueue('r1');

      // Alguien lo tiene en la mano ahora mismo.
      await rig.store.claimReady(ownerId: kUser, now: rig.clock.now());
      rig.clock.advance(const Duration(minutes: 9));
      await rig.engine.syncNow();

      expect(await rig.stateOf('r1'), JobState.inFlight);
      expect(rig.transport.sent, isEmpty);
      await rig.dispose();
    },
  );

  test('pasado el lease, un ciclo con la app abierta lo rescata', () async {
    final rig = EngineRig();
    await rig.engine.syncNow();
    await rig.enqueue('r1');
    await rig.store.claimReady(ownerId: kUser, now: rig.clock.now());

    rig.clock.advance(const Duration(minutes: 11));
    final outcome = await rig.engine.syncNow();

    expect(
      await rig.stateOf('r1'),
      JobState.done,
      reason: 'no hace falta reiniciar la app para rescatar lo colgado',
    );
    expect(outcome.sent, 1);
    await rig.dispose();
  });
}
