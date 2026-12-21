// El reloj del teléfono retrocede.
//
// El orden de salida no depende del reloj (T-15), pero la espera de un trabajo
// que falló sí: se guarda como hora absoluta (`nextAttemptAt`).

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

/// Deja pasar [total] minuto a minuto, como el tiempo real: lo que arma un
/// ciclo (el próximo temporizador) se arma entre un minuto y el siguiente.
Future<void> _pass(EngineRig rig, Duration total) async {
  for (var i = 0; i < total.inMinutes; i++) {
    await rig.advance(const Duration(minutes: 1));
  }
}

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  test('un retroceso corto del reloj (la hora automática) solo alarga la '
      'espera lo que retrocedió', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [
      const JobRetry(error: JobError(code: 'http_503')),
    ]);
    await rig.engine.syncNow();

    rig.clock.rewind(const Duration(minutes: 3));
    await rig.advance(const Duration(seconds: 15));
    expect(
      await rig.stateOf('r1'),
      JobState.pending,
      reason: 'sigue esperando',
    );

    await rig.advance(const Duration(minutes: 3));
    expect(await rig.stateOf('r1'), JobState.done);
  });

  test('el orden de salida no cambia aunque el reloj retroceda entre un '
      'trabajo y otro (T-15)', () async {
    await rig.enqueue('entrada', type: JobType.visitEntry);
    rig.clock.rewind(const Duration(hours: 2));
    await rig.enqueue(
      'salida',
      type: JobType.visitExit,
      dependsOn: ['entrada'],
    );

    await rig.engine.syncNow();

    expect(rig.transport.sent.map((j) => j.id), ['entrada', 'salida']);
  });

  test(
    'un retroceso de días no deja a un trabajo esperando días',
    () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [
        const JobRetry(error: JobError(code: 'http_503')),
      ]);
      await rig.engine.syncNow();

      rig.clock.rewind(const Duration(days: 2));
      await _pass(rig, const Duration(minutes: 6));

      expect(await rig.stateOf('r1'), JobState.done);
    },
  );

  test('al empezar el ciclo, ninguna espera guardada pasa del tope', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [
      const JobRetry(error: JobError(code: 'http_503')),
    ]);
    await rig.engine.syncNow();
    final saved = (await rig.store.get('r1'))!.nextAttemptAt!;

    rig.clock.rewind(const Duration(days: 3));
    // Un disparo automático: «Sincronizar ahora» ignora la espera y la mandaría.
    await rig.engine.trigger(SyncTriggerReason.appResumed);

    final clamped = (await rig.store.get('r1'))!;
    expect(clamped.state, JobState.pending);
    expect(clamped.nextAttemptAt, isNot(saved));
    expect(
      clamped.nextAttemptAt!.difference(rig.clock.now()),
      lessThanOrEqualTo(rig.engine.retryBackoff.max),
    );
    expect(clamped.attempts, 1, reason: 'acortar no suma ni resta intentos');
  });

  test('un retroceso de días con varios esperando: todos salen dentro del '
      'tope', () async {
    for (final id in ['a', 'b', 'c']) {
      await rig.enqueue(id);
      rig.transport.script(id, [
        const JobRetry(error: JobError(code: 'http_503')),
      ]);
    }
    await rig.engine.syncNow();

    rig.clock.rewind(const Duration(days: 4));
    await _pass(rig, const Duration(minutes: 6));

    expect(await rig.withState(JobState.done), hasLength(3));
  });
}
