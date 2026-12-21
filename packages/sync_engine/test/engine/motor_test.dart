// El ciclo, resultado por resultado, y los avisos que publica.

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

import 'rig.dart';

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  test('manda los trabajos de a uno: por orden de secuencia dentro de cada '
      'carril, y los datos antes que las fotos', () async {
    await rig.enqueue('a');
    await rig.enqueue('b', type: JobType.photo);
    await rig.enqueue('c', type: JobType.visitEntry);
    await rig.enqueue('d', type: JobType.photo);

    final outcome = await rig.engine.syncNow();

    expect(rig.transport.sent.map((j) => j.id), ['a', 'c', 'b', 'd']);
    expect(outcome.sent, 4);
    expect(outcome.ok, isTrue);
  });

  test('no manda un trabajo antes de que estén hechos aquellos de los que '
      'depende', () async {
    await rig.enqueue('entrada', type: JobType.visitEntry);
    await rig.enqueue(
      'salida',
      type: JobType.visitExit,
      dependsOn: ['entrada'],
    );
    rig.transport.script('entrada', [
      const JobRetry(error: JobError(code: 'http_503')),
    ]);

    await rig.engine.syncNow();
    expect(rig.transport.sendsOf('salida'), 0);

    await rig.advance(const Duration(seconds: 15));
    expect(rig.transport.sent.map((j) => j.id), [
      'entrada',
      'entrada',
      'salida',
    ]);
  });

  test('«hecho» guarda lo que devolvió el servidor, y «ya estaba» también es '
      'éxito', () async {
    await rig.enqueue('r1');
    await rig.enqueue('r2');
    rig.transport.script('r1', [
      const JobDone(result: {'report_id': 'srv-1'}),
    ]);
    rig.transport.script('r2', [const JobDone(alreadyExisted: true)]);

    final outcome = await rig.engine.syncNow();

    expect(outcome.sent, 2);
    final r1 = (await rig.store.get('r1'))!;
    expect(r1.state, JobState.done);
    expect(r1.result, {'report_id': 'srv-1'});
    expect(r1.finishedAt, isNotNull);
    expect(await rig.stateOf('r2'), JobState.done);
  });

  test(
    'una falla pasajera suma un intento y deja al trabajo esperando; el ciclo '
    'sigue con el resto',
    () async {
      await rig.enqueue('r1');
      await rig.enqueue('r2');
      rig.transport.script('r1', [
        const JobRetry(
          error: JobError(code: 'http_503', message: 'Probá más tarde'),
        ),
      ]);
      final at = rig.clock.now();

      final outcome = await rig.engine.syncNow();

      expect(outcome.ok, isTrue, reason: 'el ciclo no se cortó');
      expect(outcome.sent, 1);
      expect(outcome.retried, 1);
      expect(rig.transport.sendsOf('r2'), 1);
      final r1 = (await rig.store.get('r1'))!;
      expect(r1.state, JobState.pending);
      expect(r1.attempts, 1);
      expect(r1.lastError!.code, 'http_503');
      expect(r1.nextAttemptAt, at.add(const Duration(seconds: 15)));

      // Sin tope de intentos: sale cuando vence su espera.
      await rig.advance(const Duration(seconds: 15));
      expect(await rig.stateOf('r1'), JobState.done);
    },
  );

  test(
    'sin red: el aviso dice «sin conexión» hasta que un envío llega',
    () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [
        const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
      ]);

      await rig.engine.syncNow();
      expect(rig.progress.latest!.phase, SyncPhase.offline);
      expect(rig.progress.latest!.pendingJobs, 1);

      rig.triggers.fire(SyncTriggerReason.networkRestored);
      await rig.settle();
      expect(rig.progress.latest!.phase, SyncPhase.idle);
      expect(rig.progress.latest!.isAllSent, isTrue);
    },
  );

  test('publica «sincronizando» al empezar y cómo quedó al terminar', () async {
    await rig.enqueue('r1');
    await rig.enqueue('r2');
    rig.transport.script('r2', [const JobInvalid(error: JobError(code: 'X'))]);
    final at = rig.clock.now();

    await rig.engine.syncNow();

    // Avisa al empezar, después de cada trabajo (lo que falta baja) y al cerrar.
    final published = rig.progress.published;
    expect(published.map((p) => p.phase), [
      for (var i = 0; i < published.length - 1; i++) SyncPhase.syncing,
      SyncPhase.idle,
    ]);
    expect(published.first.pendingJobs, 2);
    final pendings = [for (final p in published) p.pendingJobs];
    expect(pendings, orderedEquals([...pendings]..sort((a, b) => b.compareTo(a))));
    final last = rig.progress.latest!;
    expect(last.pendingJobs, 0);
    expect(last.invalidJobs, 1);
    expect(last.lastFullSyncAt, at);
  });

  test('con el 429 el aviso dice «esperando» y cuenta lo que falta', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [
      const JobThrottled(retryAfter: Duration(seconds: 30)),
    ]);

    await rig.engine.syncNow();

    expect(rig.progress.latest!.phase, SyncPhase.waiting);
    expect(rig.progress.latest!.pendingJobs, 1);
    expect(rig.progress.latest!.lastFullSyncAt, isNull);
  });

  test(
    'progressNow() da la foto de ahora, sin esperar el primer aviso',
    () async {
      await rig.enqueue('r1');

      final snapshot = await rig.engine.progressNow();

      expect(snapshot.pendingJobs, 1);
      expect(snapshot.phase, SyncPhase.idle);
      expect(rig.progress.latest, isNull, reason: 'consultar no publica');
    },
  );

  test('un motor sin puertos de avisos ni de disparos anda igual', () async {
    final store = InMemoryJobStore();
    final transport = FakeJobTransport();
    final engine = SyncEngine(
      store: store,
      transport: transport,
      session: FakeSession(kUser),
    );
    await store.enqueue(
      NewJob(
        id: 'r1',
        type: JobType.report,
        ownerId: kUser,
        createdAt: DateTime.utc(2026),
      ),
    );

    final outcome = await engine.syncNow();

    expect(outcome.sent, 1);
    await engine.dispose();
  });

  test(
    'purge() borra lo hecho hace más de 7 días y no lo que alguien espera',
    () async {
      await rig.enqueue('viejo');
      await rig.engine.syncNow();
      rig.clock.advance(const Duration(days: 8));
      await rig.enqueue('nuevo');
      await rig.engine.syncNow();

      final purged = await rig.engine.purge();

      expect(purged, 1);
      expect(await rig.store.get('viejo'), isNull);
      expect(await rig.stateOf('nuevo'), JobState.done);
    },
  );
}
