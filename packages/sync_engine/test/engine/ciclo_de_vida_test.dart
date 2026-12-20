// El motor tiene un ciclo de vida atado al de la app (portado de Colportores:
// ciclo_de_vida_test).
//
// `flush()` es lo que la app llama cuando el sistema la manda a segundo plano:
// si vuelve antes de que el dato salga, la promesa no vale nada. Y `dispose()`
// tiene que dejar el motor quieto de verdad.

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  test('flush() espera de verdad, aunque haya un ciclo corriendo', () async {
    // Algo ya está subiendo…
    await rig.enqueue('visita', type: JobType.visitEntry);
    rig.transport.hold('visita');
    final running = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);

    // …y el piletero cierra un reporte justo antes de que el sistema mande la
    // app a segundo plano.
    await rig.enqueue('reporte');
    await rig.fire(SyncTriggerReason.jobEnqueued);
    final flushed = rig.engine.flush();
    rig.transport.release('visita');
    await flushed;

    expect(
      await rig.stateOf('reporte'),
      JobState.done,
      reason:
          'si flush() vuelve antes de que el reporte salga, la app se '
          'va a segundo plano con el dato adentro',
    );
    expect(await rig.withState(JobState.pending), isEmpty);
    await running;
  });

  test('flush() sin nada pendiente no cuelga', () async {
    await rig.engine.flush();
  });

  test('después de dispose() el motor queda quieto', () async {
    await rig.enqueue('r1');
    await rig.engine.dispose();

    expect(rig.engine.syncNow, throwsStateError);
    expect(
      () => rig.engine.trigger(SyncTriggerReason.manual),
      throwsStateError,
    );
    expect(rig.engine.flush, throwsStateError);
    // Un disparo que llega igual (el puerto no es del motor) se ignora.
    await rig.fire(SyncTriggerReason.appStarted);
    await rig.fire(SyncTriggerReason.jobEnqueued);
    await rig.advance(const Duration(minutes: 1));
    expect(rig.transport.sent, isEmpty);
    expect(rig.clock.pendingTasks, 0);
  });

  test('dispose() dos veces no explota', () async {
    await rig.engine.dispose();
    await rig.engine.dispose();
  });

  test('dispose() en medio de un envío deja registrado lo que contestó el '
      'servidor', () async {
    await rig.enqueue('r1');
    await rig.enqueue('r2');
    rig.transport.hold('r1');
    final running = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);

    await rig.engine.dispose();
    rig.transport.release('r1');
    await running;

    expect(
      await rig.stateOf('r1'),
      JobState.done,
      reason: 'lo que el servidor ya aceptó no se pierde',
    );
    expect(
      await rig.stateOf('r2'),
      JobState.pending,
      reason: 'un motor apagado no manda nada más',
    );
    expect(rig.transport.sendsOf('r2'), 0);
  });
}
