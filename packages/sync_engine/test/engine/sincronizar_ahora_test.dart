// «Sincronizar ahora» no espera el próximo intento de las fallas pasajeras
// (front-pileteria-pileteros-mobile#94). Los demás disparos sí lo esperan, y
// ninguno se saltea la espera de un 429 ni toca lo inválido.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

JobRetry _retry([String code = 'http_503']) =>
    JobRetry(error: JobError(code: code));

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  Future<SyncJob> job(String id) async => (await rig.store.get(id))!;

  group('el manual manda lo que espera por una falla pasajera', () {
    test('un trabajo en espera por un 503 sale ya, sin esperar', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_retry()]);
      await rig.engine.syncNow();
      expect((await job('r1')).nextAttemptAt, isNotNull);

      final outcome = await rig.engine.syncNow();

      expect(rig.transport.sendsOf('r1'), 2);
      expect(outcome.sent, 1);
      expect(await rig.stateOf('r1'), JobState.done);
    });

    test('también el que espera por falta de red o tiempo agotado', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      rig.transport
        ..script('a', [_retry('timeout')])
        ..script('b', [_retry('http_500')]);
      await rig.engine.syncNow();

      await rig.engine.syncNow();

      expect(await rig.stateOf('a'), JobState.done);
      expect(await rig.stateOf('b'), JobState.done);
    });

    test('si vuelve a fallar, queda con su espera nueva y suma el intento',
        () async {
      await rig.enqueue('a');
      await rig.enqueue('b', owner: 'otro');
      rig.transport.script('a', [_retry(), _retry()]);
      await rig.engine.syncNow();
      final first = (await job('a')).nextAttemptAt!;

      await rig.engine.syncNow();
      final second = await job('a');

      // Volvió a fallar: espera nueva, la del segundo intento (30 s), y suma.
      expect(second.attempts, 2);
      expect(second.nextAttemptAt!.difference(rig.clock.now()),
          const Duration(seconds: 30));
      expect(second.nextAttemptAt, isNot(first));
      expect(await rig.stateOf('b'), JobState.pending, reason: 'ajeno');
    });

    test('lo que vuelve a fallar no se retoma en el mismo ciclo', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      rig.transport.script('a', List.generate(10, (_) => _retry()));
      await rig.engine.syncNow();
      expect(rig.transport.sendsOf('a'), 1);

      final outcome = await rig.engine.syncNow();

      expect(rig.transport.sendsOf('a'), 2, reason: 'una sola vez por ciclo');
      expect(outcome.retried, 1);
      expect(await rig.stateOf('b'), JobState.done);
    });

    test('lo que depende del que esperaba sale en el mismo ciclo', () async {
      await rig.enqueue('rep');
      await rig.enqueue('foto', type: JobType.photo, dependsOn: ['rep']);
      rig.transport.script('rep', [_retry()]);
      await rig.engine.syncNow();
      expect(await rig.stateOf('foto'), JobState.pending);

      final outcome = await rig.engine.syncNow();

      expect(outcome.sent, 2);
      expect(await rig.stateOf('foto'), JobState.done);
    });

    test('los datos siguen saliendo antes que las fotos', () async {
      await rig.enqueue('foto', type: JobType.photo);
      await rig.enqueue('dato');
      rig.transport
        ..script('foto', [_retry()])
        ..script('dato', [_retry()]);
      await rig.engine.syncNow();
      rig.transport.sent.clear();

      await rig.engine.syncNow();

      expect(rig.transport.sent.map((j) => j.id), ['dato', 'foto']);
    });

    test('con el reloj retrocedido días también sale ya', () async {
      await rig.enqueue('a');
      rig.transport.script('a', [_retry()]);
      await rig.engine.syncNow();
      rig.clock.rewind(const Duration(days: 3));

      await rig.engine.syncNow();

      expect(await rig.stateOf('a'), JobState.done);
    });
  });

  group('los otros disparos siguen respetando la espera', () {
    test('abrir, volver, recuperar la red, sesión, encolar y timer', () async {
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
    });

    test('el temporizador manda al trabajo recién al vencer su espera', () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [_retry()]);
      await rig.engine.syncNow();

      await rig.advance(const Duration(seconds: 14));
      expect(rig.transport.sendsOf('r1'), 1);
      await rig.advance(const Duration(seconds: 1));

      expect(rig.transport.sendsOf('r1'), 2);
    });

    test('después de un manual, un disparo automático vuelve a esperar', () async {
      await rig.enqueue('a');
      rig.transport.script('a', List.generate(3, (_) => _retry()));
      await rig.engine.syncNow();
      await rig.engine.syncNow();
      expect(rig.transport.sendsOf('a'), 2);

      await rig.engine.trigger(SyncTriggerReason.appResumed);

      expect(rig.transport.sendsOf('a'), 2);
    });
  });

  group('lo que el manual no se saltea', () {
    test('la espera de un 429: no manda nada hasta su Retry-After', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      rig.transport
        ..script('a', [_retry()])
        ..script('b', [
          const JobThrottled(retryAfter: Duration(seconds: 30)),
        ]);
      await rig.engine.syncNow(); // a espera por un 503; b recibe el 429
      expect(rig.transport.sendsOf('a'), 1);
      expect(rig.transport.sendsOf('b'), 1);
      expect(rig.engine.throttledUntil, isNotNull);

      final outcome = await rig.engine.syncNow();

      expect(outcome.throttledUntil, isNotNull);
      expect(rig.transport.sendsOf('a'), 1, reason: 'el 503 espera al 429');
      expect(rig.transport.sendsOf('b'), 1);
    });

    test('al vencer el 429, el manual sí manda lo que esperaba por un 503',
        () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      rig.transport
        ..script('a', [_retry()])
        ..script('b', [
          const JobThrottled(retryAfter: Duration(seconds: 5)),
        ]);
      await rig.engine.syncNow();
      await rig.advance(const Duration(seconds: 6)); // vence el 429
      expect(rig.transport.sendsOf('a'), 1, reason: 'el timer respeta su espera');

      await rig.engine.syncNow();

      expect(await rig.stateOf('a'), JobState.done);
    });

    test('mientras dura el 429 el aviso dice hasta cuándo, también tras un '
        'manual', () async {
      await rig.enqueue('a');
      rig.transport.script('a', [
        const JobThrottled(retryAfter: Duration(seconds: 30)),
      ]);
      await rig.engine.syncNow();
      final until = rig.engine.throttledUntil!;
      expect(rig.progress.latest!.phase, SyncPhase.waiting);
      expect(rig.progress.latest!.waitingUntil, until);

      await rig.engine.syncNow();
      expect(rig.progress.latest!.phase, SyncPhase.waiting);
      expect(rig.progress.latest!.waitingUntil, until);

      await rig.advance(const Duration(seconds: 31));
      expect(rig.progress.latest!.waitingUntil, isNull);
    });

    test('un trabajo inválido: solo el piletero lo vuelve a poner', () async {
      await rig.enqueue('a');
      rig.transport.script('a', [
        const JobInvalid(error: JobError(code: 'rechazado')),
      ]);
      await rig.engine.syncNow();

      await rig.engine.syncNow();
      await rig.engine.syncNow();

      expect(rig.transport.sendsOf('a'), 1);
      expect(await rig.stateOf('a'), JobState.invalid);
    });

    test('lo de otro usuario queda intacto', () async {
      await rig.enqueue('mio');
      await rig.enqueue('ajeno', owner: 'otro');
      rig.transport.script('mio', [_retry()]);
      await rig.engine.syncNow();

      await rig.engine.syncNow();

      expect(rig.transport.sendsOf('ajeno'), 0);
    });
  });
}
