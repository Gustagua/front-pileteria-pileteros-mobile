// Dos cosas al mismo tiempo (portado de Colportores: concurrencia_test).
//
// Los disparos son automáticos y el piletero aprieta botones cuando quiere:
// vuelve la red justo mientras sube, o toca «Sincronizar ahora» con un ciclo en
// marcha. Nada de eso puede mandar un trabajo dos veces.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  test('un disparo durante un ciclo no arranca otro en paralelo', () async {
    await rig.enqueue('r1');
    rig.transport.hold('r1');
    final running = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);

    // Vuelve la red y el piletero vuelve a la app, con el envío en el aire.
    final skipped = await rig.engine.trigger(SyncTriggerReason.networkRestored);
    final skippedToo = await rig.engine.trigger(SyncTriggerReason.appResumed);
    expect(skipped.skipped, isTrue);
    expect(skippedToo.skipped, isTrue);
    expect(rig.transport.sendsOf('r1'), 1);
    expect(await rig.withState(JobState.inFlight), hasLength(1));

    rig.transport.release('r1');
    await running;
    await rig.settle();

    expect(
      rig.transport.sendsOf('r1'),
      1,
      reason: 'dos ciclos pisándose mandarían el mismo reporte dos veces',
    );
    expect(await rig.withState(JobState.inFlight), isEmpty);
    expect(await rig.withState(JobState.pending), isEmpty);
  });

  test('el disparo que llegó durante el ciclo corre uno más al terminar, para '
      'no tirar la señal', () async {
    await rig.enqueue('r1');
    rig.transport.hold('r1');
    final running = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);

    // Algo nuevo entra mientras el ciclo está ocupado y vuelve la red.
    await rig.enqueue('r2');
    await rig.engine.trigger(SyncTriggerReason.networkRestored);
    rig.transport.release('r1');
    await running;
    await rig.settle();

    expect(
      await rig.stateOf('r2'),
      JobState.done,
      reason:
          'si vuelve la red durante un ciclo, esa es justo la señal que '
          'no hay que tirar',
    );
    expect(rig.transport.sendsOf('r1'), 1);
    expect(rig.transport.sendsOf('r2'), 1);
  });

  test('«Sincronizar ahora» con un ciclo en marcha espera su turno y corre el '
      'suyo', () async {
    await rig.enqueue('r1');
    rig.transport.hold('r1');
    final first = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);
    await rig.enqueue('r2');

    final second = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);
    expect(rig.transport.sendsOf('r2'), 0, reason: 'espera su turno');

    rig.transport.release('r1');
    final firstOutcome = await first;
    final secondOutcome = await second;

    expect(firstOutcome.skipped, isFalse);
    expect(
      secondOutcome.skipped,
      isFalse,
      reason: 'el botón nunca queda sin hacer nada',
    );
    expect(await rig.stateOf('r2'), JobState.done);
    expect(rig.transport.sent.map((j) => j.id), ['r1', 'r2']);
  });
}
