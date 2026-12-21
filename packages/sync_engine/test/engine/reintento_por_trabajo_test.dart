// Reintento por trabajo: una falla pasajera es del trabajo, no del ciclo.
// Espera creciente, sin máximo de intentos, y un solo temporizador.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

JobRetry _retry([String code = 'http_503', Duration? after]) => JobRetry(
  error: JobError(code: code),
  after: after,
);

JobRetry _noNetwork() =>
    const JobRetry(error: JobError(code: 'sin_red'), networkDown: true);

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  Future<SyncJob> job(String id) async => (await rig.store.get(id))!;

  group('espera creciente', () {
    test(
      '15 s, 30 s, 1 min, 2 min y 5 min de tope, intento tras intento',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', List.generate(7, (_) => _retry()));
        const waits = [
          Duration(seconds: 15),
          Duration(seconds: 30),
          Duration(minutes: 1),
          Duration(minutes: 2),
          Duration(minutes: 5),
          Duration(minutes: 5),
          Duration(minutes: 5),
        ];

        for (var i = 0; i < waits.length; i++) {
          // El primer intento lo pide el piletero; los siguientes salen solos
          // al vencer la espera (un «Sincronizar ahora» no la esperaría).
          if (i == 0) await rig.engine.syncNow();
          final r1 = await job('r1');
          expect(r1.attempts, i + 1);
          expect(
            r1.nextAttemptAt!.difference(rig.clock.now()),
            waits[i],
            reason: 'espera tras el intento ${i + 1}',
          );
          // Un segundo antes de que venza, nada sale.
          await rig.advance(waits[i] - const Duration(seconds: 1));
          expect(rig.transport.sendsOf('r1'), i + 1);
          await rig.advance(const Duration(seconds: 1));
          expect(rig.transport.sendsOf('r1'), i + 2, reason: 'sale al vencer');
        }
      },
    );

    test(
      'no hay máximo de intentos: nunca pasa a inválido ni se abandona',
      () async {
        await rig.enqueue('r1');
        rig.transport.respondWith((_) => _retry());

        await rig.engine.syncNow();
        for (var i = 0; i < 80; i++) {
          await rig.advance(const Duration(minutes: 5));
        }

        final r1 = await job('r1');
        expect(r1.attempts, greaterThan(60));
        expect(r1.state, JobState.pending);
        expect(await rig.withState(JobState.invalid), isEmpty);
        expect(
          r1.nextAttemptAt!.difference(rig.clock.now()),
          lessThanOrEqualTo(const Duration(minutes: 5)),
          reason: 'la espera se quedó en el tope',
        );

        // Cuando el servidor por fin lo acepta, sale.
        rig.transport.respondWith((_) => const JobDone());
        await rig.advance(const Duration(minutes: 5));
        expect(await rig.stateOf('r1'), JobState.done);
      },
    );

    test('lo que pide el servidor manda, con el mismo tope de 5 min', () async {
      await rig.enqueue('corto');
      await rig.enqueue('largo');
      rig.transport
        ..script('corto', [_retry('http_503', const Duration(seconds: 40))])
        ..script('largo', [_retry('http_503', const Duration(hours: 1))]);
      final at = rig.clock.now();

      await rig.engine.syncNow();

      expect(
        (await job('corto')).nextAttemptAt,
        at.add(const Duration(seconds: 40)),
      );
      expect(
        (await job('largo')).nextAttemptAt,
        at.add(const Duration(minutes: 5)),
      );
    });

    test('un pedido en cero se trata como si no hubiera pedido', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_retry('http_503', Duration.zero)]);
      final at = rig.clock.now();

      await rig.engine.syncNow();

      expect(
        (await job('r1')).nextAttemptAt,
        at.add(const Duration(seconds: 15)),
      );
    });

    test('las esperas se pueden cambiar al armar el motor', () async {
      final fast = EngineRig();
      final engine = SyncEngine(
        store: fast.store,
        transport: fast.transport,
        session: fast.session,
        clock: fast.clock,
        retryBackoff: const RetryBackoff(steps: [Duration(seconds: 1)]),
      );
      await fast.enqueue('r1');
      fast.transport.script('r1', [_retry()]);
      final at = fast.clock.now();

      await engine.syncNow();

      expect(
        (await fast.store.get('r1'))!.nextAttemptAt,
        at.add(const Duration(seconds: 1)),
      );
      await engine.dispose();
      await fast.dispose();
    });
  });

  group('el ciclo sigue', () {
    test('un reporte trabado no frena al siguiente', () async {
      await rig.enqueue('trabado');
      await rig.enqueue('siguiente');
      rig.transport.script('trabado', [_retry()]);

      final outcome = await rig.engine.syncNow();

      expect(outcome.sent, 1);
      expect(await rig.stateOf('siguiente'), JobState.done);
      expect(await rig.stateOf('trabado'), JobState.pending);
    });

    test('lo que depende del trabado espera; sus hermanos no', () async {
      await rig.enqueue('trabado');
      await rig.enqueue('foto', type: JobType.photo, dependsOn: ['trabado']);
      await rig.enqueue('otro');
      rig.transport.script('trabado', [_retry()]);

      await rig.engine.syncNow();

      expect(rig.transport.sendsOf('foto'), 0);
      expect(await rig.stateOf('otro'), JobState.done);

      // Al vencer la espera, el trabado sale y la foto sale en el mismo ciclo.
      await rig.advance(const Duration(seconds: 15));
      expect(rig.transport.sent.map((j) => j.id), [
        'trabado',
        'otro',
        'trabado',
        'foto',
      ]);
      expect(await rig.stateOf('foto'), JobState.done);
    });

    test(
      'un disparo antes de que venza la espera no manda al trabajo',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', [_retry()]);
        await rig.engine.syncNow();

        for (final reason in [
          SyncTriggerReason.appStarted,
          SyncTriggerReason.appResumed,
          SyncTriggerReason.networkRestored,
          SyncTriggerReason.jobEnqueued,
          SyncTriggerReason.sessionChanged,
        ]) {
          await rig.engine.trigger(reason);
        }

        expect(rig.transport.sendsOf('r1'), 1);
        expect(await rig.stateOf('r1'), JobState.pending);
      },
    );

    test('el resultado del ciclo cuenta lo que quedó esperando', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      await rig.enqueue('c');
      rig.transport
        ..script('a', [_retry()])
        ..script('c', [_retry()]);

      final outcome = await rig.engine.syncNow();

      expect(outcome.retried, 2);
      expect(outcome.sent, 1);
      expect(rig.progress.latest!.pendingJobs, 2);
      expect(rig.progress.latest!.phase, SyncPhase.idle);
    });

    test('una falla que no es de red no enciende «sin conexión»', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_noNetwork()]);
      await rig.engine.syncNow();
      expect(rig.progress.latest!.phase, SyncPhase.offline);

      await rig.enqueue('r2');
      rig.transport.script('r2', [_retry()]);
      await rig.engine.syncNow();

      expect(rig.progress.latest!.phase, SyncPhase.idle);
    });
  });

  group('un solo temporizador, para el que vence primero', () {
    test('al vencer la espera sale solo, sin ningún disparo', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_retry()]);
      await rig.engine.syncNow();

      expect(rig.clock.pendingTasks, 1);
      expect(
        rig.clock.nextTaskAt,
        rig.clock.now().add(const Duration(seconds: 15)),
      );

      await rig.advance(const Duration(seconds: 15));

      expect(await rig.stateOf('r1'), JobState.done);
      expect(rig.clock.pendingTasks, 0, reason: 'ya no queda nada esperando');
    });

    test('con varios esperando hay uno solo, para el más próximo', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      await rig.enqueue('c');
      rig.transport
        ..script('a', [_retry('x', const Duration(minutes: 2))])
        ..script('b', [_retry('x', const Duration(seconds: 20))])
        ..script('c', [_retry('x', const Duration(minutes: 1))]);
      final at = rig.clock.now();

      await rig.engine.syncNow();

      expect(rig.clock.pendingTasks, 1);
      expect(rig.clock.nextTaskAt, at.add(const Duration(seconds: 20)));

      // Al vencer el primero se arma el siguiente.
      await rig.advance(const Duration(seconds: 20));
      expect(await rig.stateOf('b'), JobState.done);
      expect(rig.clock.pendingTasks, 1);
      expect(rig.clock.nextTaskAt, at.add(const Duration(minutes: 1)));
    });

    test('sin nada esperando no queda ningún temporizador', () async {
      await rig.enqueue('r1');
      await rig.engine.syncNow();

      expect(rig.clock.pendingTasks, 0);
    });

    test('apagar el motor cancela el temporizador', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_retry()]);
      await rig.engine.syncNow();
      expect(rig.clock.pendingTasks, 1);

      await rig.engine.dispose();

      expect(rig.clock.pendingTasks, 0);
    });

    test('el temporizador no pasa por encima de un 429', () async {
      await rig.enqueue('r1');
      await rig.enqueue('r2');
      rig.transport
        ..script('r1', [_retry()])
        ..script('r2', [const JobThrottled(retryAfter: Duration(seconds: 30))]);
      await rig.engine.syncNow();

      await rig.advance(const Duration(seconds: 15));
      expect(
        rig.transport.sendsOf('r1'),
        1,
        reason: 'toda la subida espera lo que pidió el servidor',
      );

      await rig.advance(const Duration(seconds: 15));
      expect(await rig.stateOf('r1'), JobState.done);
      expect(await rig.stateOf('r2'), JobState.done);
    });
  });

  group('falla de red', () {
    test(
      'corta el ciclo y el trabajo no espera: sale apenas vuelve la red',
      () async {
        await rig.enqueue('r1');
        await rig.enqueue('r2');
        rig.transport.script('r1', [_noNetwork()]);

        final outcome = await rig.engine.syncNow();

        expect(outcome.failure, isA<JobRetry>());
        expect(rig.transport.sendsOf('r2'), 0, reason: 'sin red no se sigue');
        final r1 = await job('r1');
        expect(r1.attempts, 1);
        expect(r1.nextAttemptAt, isNull);

        await rig.fire(SyncTriggerReason.networkRestored);
        await rig.settle();

        expect(await rig.stateOf('r1'), JobState.done);
        expect(await rig.stateOf('r2'), JobState.done);
      },
    );

    test('si la red no avisa que volvió, el motor prueba solo', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_noNetwork(), _noNetwork()]);
      await rig.engine.syncNow();
      expect(rig.clock.pendingTasks, 1);

      await rig.advance(const Duration(seconds: 15));
      expect(rig.transport.sendsOf('r1'), 2);
      expect(await rig.stateOf('r1'), JobState.pending);

      // La segunda prueba espera más: 30 s.
      await rig.advance(const Duration(seconds: 29));
      expect(rig.transport.sendsOf('r1'), 2);
      await rig.advance(const Duration(seconds: 1));
      expect(await rig.stateOf('r1'), JobState.done);
      expect(rig.clock.pendingTasks, 0);
    });
  });

  test('la espera sobrevive a reiniciar la app: está en el almacén', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [_retry()]);
    await rig.engine.syncNow();
    await rig.engine.dispose();

    // La app arranca de nuevo sobre la misma cola y el mismo reloj.
    final restarted = EngineRig(store: rig.store, clock: rig.clock);
    await restarted.engine.trigger(SyncTriggerReason.appStarted);
    expect(restarted.transport.sendsOf('r1'), 0, reason: 'todavía espera');
    expect(restarted.clock.pendingTasks, 1);

    await restarted.advance(const Duration(seconds: 15));

    expect(restarted.transport.sendsOf('r1'), 1);
    expect(await restarted.stateOf('r1'), JobState.done);
    await restarted.dispose();
  });

  test('401 y 429 no ponen espera al trabajo ni suman intentos', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [
      const JobNeedsSession(),
      const JobThrottled(retryAfter: Duration(seconds: 5)),
    ]);

    await rig.engine.syncNow();
    expect((await job('r1')).nextAttemptAt, isNull);
    await rig.engine.syncNow();
    expect((await job('r1')).nextAttemptAt, isNull);

    expect((await job('r1')).attempts, 0);
  });
}
