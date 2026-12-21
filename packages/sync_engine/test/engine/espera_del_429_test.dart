// Un 429 frena toda la subida hasta su Retry-After (tope 60 s; sin encabezado,
// 5 s). La espera es en memoria y el motor despierta solo al vencer (portado de
// Colportores: espera_del_429_test).

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

import 'rig.dart';

JobThrottled _throttled([Duration? after]) => JobThrottled(retryAfter: after);

void main() {
  late EngineRig rig;
  final start = FakeClock().now();

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  group('429 con Retry-After', () {
    test('no se sube nada hasta que pasa lo que pidió el servidor', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);

      final first = await rig.engine.syncNow();
      expect(first.failure, isA<JobThrottled>());
      expect(rig.transport.sendsOf('r1'), 1);
      final job = (await rig.store.get('r1'))!;
      expect(
        job.state,
        JobState.pending,
        reason: 'el 429 no pierde el trabajo: vuelve a pending',
      );
      expect(job.attempts, 0, reason: 'el 429 no es un intento fallido');

      // A los 29 s sigue frenado: ni siquiera se llama al transporte.
      await rig.advance(const Duration(seconds: 29));
      final during = await rig.engine.syncNow();
      expect(rig.transport.sendsOf('r1'), 1, reason: 'sin reintento');
      expect(during.sent, 0);
      expect(during.throttledUntil, start.add(const Duration(seconds: 30)));
      expect(await rig.stateOf('r1'), JobState.pending);

      // Vencida la espera, el motor sube solo.
      await rig.advance(const Duration(seconds: 1));
      expect(rig.transport.sendsOf('r1'), 2);
      expect(await rig.stateOf('r1'), JobState.done);
      expect(rig.engine.throttledUntil, isNull);
    });

    test('un Retry-After más largo que el tope espera 60 s', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_throttled(const Duration(hours: 1))]);
      await rig.engine.syncNow();

      await rig.advance(const Duration(seconds: 59));
      await rig.engine.syncNow();
      expect(rig.transport.sendsOf('r1'), 1);

      await rig.advance(const Duration(seconds: 1));
      expect(rig.transport.sendsOf('r1'), 2);
      expect(await rig.stateOf('r1'), JobState.done);
    });
  });

  group('429 sin Retry-After', () {
    test('espera 5 s fijos en vez de reintentar al instante', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_throttled()]);
      await rig.engine.syncNow();

      await rig.engine.syncNow();
      expect(rig.transport.sendsOf('r1'), 1, reason: 'sin ráfaga');

      await rig.advance(const Duration(seconds: 4));
      expect(rig.transport.sendsOf('r1'), 1);

      await rig.advance(const Duration(seconds: 1));
      expect(rig.transport.sendsOf('r1'), 2);
      expect(await rig.stateOf('r1'), JobState.done);
    });

    test('un Retry-After en cero cuenta como sin encabezado', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_throttled(Duration.zero)]);
      await rig.engine.syncNow();

      await rig.engine.syncNow();
      expect(rig.transport.sendsOf('r1'), 1);
      await rig.advance(const Duration(seconds: 5));
      expect(rig.transport.sendsOf('r1'), 2);
    });
  });

  group('alcance de la espera', () {
    test(
      'una ráfaga de disparos durante la espera no genera reintentos',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);
        await rig.engine.syncNow();

        for (final reason in [
          SyncTriggerReason.networkRestored,
          SyncTriggerReason.appResumed,
          SyncTriggerReason.jobEnqueued,
          SyncTriggerReason.manual,
          SyncTriggerReason.manual,
        ]) {
          await rig.engine.trigger(reason);
        }
        expect(
          rig.transport.sendsOf('r1'),
          1,
          reason: 'un solo intento contra el servidor que pidió esperar',
        );
      },
    );

    test('frena la subida de todo, no solo del trabajo que rebotó', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);
      await rig.engine.syncNow();

      // Un trabajo nuevo de otro tipo durante la espera tampoco sale.
      await rig.enqueue('v1', type: JobType.visitEntry);
      await rig.engine.syncNow();
      expect(rig.transport.sent.map((j) => j.id), ['r1']);
      expect(await rig.withState(JobState.pending), hasLength(2));

      await rig.advance(const Duration(seconds: 30));
      expect(await rig.stateOf('r1'), JobState.done);
      expect(await rig.stateOf('v1'), JobState.done);
    });

    test('otras fallas transitorias no frenan la subida', () async {
      await rig.enqueue('r1');
      await rig.enqueue('r2');
      rig.transport.script('r1', [
        const JobRetry(error: JobError(code: 'http_503')),
      ]);

      final first = await rig.engine.syncNow();

      expect(first.throttledUntil, isNull);
      expect(rig.transport.sendsOf('r2'), 1, reason: 'el resto sigue saliendo');

      // Lo que falló espera lo suyo (15 s), no lo que espera un 429.
      await rig.advance(const Duration(seconds: 15));
      expect(rig.transport.sendsOf('r1'), 2);
      expect(await rig.stateOf('r1'), JobState.done);
    });
  });

  group('casos límite', () {
    test('un segundo 429 al volver renueva la espera', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [
        _throttled(const Duration(seconds: 10)),
        _throttled(const Duration(seconds: 20)),
      ]);
      await rig.engine.syncNow();

      // Vence la primera espera: el motor reintenta solo y vuelve a rebotar.
      await rig.advance(const Duration(seconds: 10));
      expect(rig.transport.sendsOf('r1'), 2);
      expect(
        rig.engine.throttledUntil,
        rig.clock.now().add(const Duration(seconds: 20)),
      );

      await rig.advance(const Duration(seconds: 19));
      expect(rig.transport.sendsOf('r1'), 2, reason: 'espera renovada');

      await rig.advance(const Duration(seconds: 1));
      expect(rig.transport.sendsOf('r1'), 3);
      expect(await rig.stateOf('r1'), JobState.done);
    });

    test(
      'la espera no se persiste: un motor nuevo sobre la misma cola sube',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);
        await rig.engine.syncNow();
        await rig.engine.dispose();

        // La app se cerró y se volvió a abrir con la cola en disco.
        final reopened = EngineRig(store: rig.store, clock: rig.clock);
        await reopened.engine.syncNow();
        expect(reopened.transport.sendsOf('r1'), 1);
        expect(await reopened.stateOf('r1'), JobState.done);
        await reopened.dispose();
      },
    );

    test(
      'lo que se escribe durante la espera sube al vencer, sin pérdidas',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);
        await rig.engine.syncNow();

        for (var i = 2; i <= 4; i++) {
          await rig.enqueue('r$i');
          await rig.engine.syncNow();
        }
        expect(rig.transport.sent, hasLength(1));

        await rig.advance(const Duration(seconds: 30));
        expect(await rig.withState(JobState.done), hasLength(4));
        expect(await rig.withState(JobState.pending), isEmpty);
      },
    );
  });

  group('reanudación al vencer la espera', () {
    test(
      'dos trabajos encolados dentro de la espera suben solos a los 65 s',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);
        await rig.engine.syncNow();

        // Dos encolados dentro de la espera: sus disparos se descartan porque la
        // subida está frenada.
        await rig.enqueue('r2');
        await rig.fire(SyncTriggerReason.jobEnqueued);
        await rig.enqueue('r3');
        await rig.fire(SyncTriggerReason.jobEnqueued);
        await rig.advance(const Duration(seconds: 10));
        expect(rig.transport.sent, hasLength(1), reason: 'sigue frenada');

        // Sin ningún disparo más, el motor despierta solo al vencer.
        await rig.advance(const Duration(seconds: 55));
        expect(await rig.withState(JobState.done), hasLength(3));
        expect(await rig.withState(JobState.pending), isEmpty);
        expect(
          rig.transport.sent,
          hasLength(4),
          reason: 'un solo intento al vencer, no una ráfaga',
        );
      },
    );

    test(
      'un disparo durante la espera no sube, pero la reanudación sí',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);
        await rig.engine.syncNow();

        rig.clock.advance(const Duration(seconds: 5));
        await rig.engine.trigger(SyncTriggerReason.appResumed);
        await rig.engine.trigger(SyncTriggerReason.jobEnqueued);
        expect(rig.transport.sendsOf('r1'), 1);

        await rig.advance(const Duration(seconds: 26));
        expect(await rig.stateOf('r1'), JobState.done);
      },
    );

    test('sin Retry-After también despierta, a los 5 s', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_throttled()]);
      await rig.engine.syncNow();

      await rig.advance(const Duration(seconds: 4));
      expect(rig.transport.sendsOf('r1'), 1);
      await rig.advance(const Duration(seconds: 1));
      expect(await rig.stateOf('r1'), JobState.done);
    });

    test(
      'si al volver hay otro 429, espera de nuevo: nunca una ráfaga',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', [
          _throttled(const Duration(seconds: 10)),
          _throttled(const Duration(seconds: 20)),
        ]);
        await rig.engine.syncNow();

        await rig.advance(const Duration(seconds: 10));
        expect(rig.transport.sendsOf('r1'), 2, reason: 'un intento al vencer');
        expect(await rig.stateOf('r1'), JobState.pending);

        await rig.advance(const Duration(seconds: 19));
        expect(rig.transport.sendsOf('r1'), 2, reason: 'espera renovada');
        await rig.advance(const Duration(seconds: 1));
        expect(rig.transport.sendsOf('r1'), 3);
        expect(await rig.stateOf('r1'), JobState.done);
      },
    );

    test('dispose cancela la reanudación pendiente', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);
      await rig.engine.syncNow();
      await rig.engine.dispose();

      expect(
        rig.clock.pendingTasks,
        0,
        reason: 'ninguna espera queda viva tras dispose',
      );
      await rig.advance(const Duration(seconds: 65));
      expect(rig.transport.sendsOf('r1'), 1);
    });

    test('un reloj que retrocede no deja la subida frenada horas', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_throttled(const Duration(seconds: 30))]);
      await rig.engine.syncNow();

      // La hora del teléfono se corrige 3 h hacia atrás.
      rig.clock.advance(const Duration(hours: -3));
      final outcome = await rig.engine.syncNow();

      expect(outcome.throttledUntil, isNull);
      expect(outcome.sent, 1);
      expect(await rig.stateOf('r1'), JobState.done);
    });
  });
}
