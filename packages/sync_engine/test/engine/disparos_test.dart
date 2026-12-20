// Qué despierta al motor: los disparos del puerto, la espera para agrupar lo
// encolado y nada más (no hay timer periódico).

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  for (final reason in [
    SyncTriggerReason.appStarted,
    SyncTriggerReason.appResumed,
    SyncTriggerReason.networkRestored,
    SyncTriggerReason.sessionChanged,
    SyncTriggerReason.manual,
  ]) {
    test('${reason.name} arranca un ciclo en el acto', () async {
      await rig.enqueue('r1');

      rig.triggers.fire(reason);
      await rig.settle();

      expect(await rig.stateOf('r1'), JobState.done);
    });
  }

  test('encolar espera 2 s para agrupar: una ráfaga es un solo ciclo', () async {
    await rig.enqueue('r1');
    await rig.fire(SyncTriggerReason.jobEnqueued);
    await rig.advance(const Duration(seconds: 1));
    await rig.enqueue('foto1', type: JobType.photo);
    await rig.fire(SyncTriggerReason.jobEnqueued);
    await rig.advance(const Duration(seconds: 1));
    await rig.enqueue('foto2', type: JobType.photo);
    await rig.fire(SyncTriggerReason.jobEnqueued);

    // Cada encolado reinicia la espera: a los 3 s del primero todavía no salió.
    await rig.advance(const Duration(milliseconds: 1999));
    expect(rig.transport.sent, isEmpty);

    await rig.advance(const Duration(milliseconds: 1));
    expect(rig.transport.sent.map((j) => j.id), ['r1', 'foto1', 'foto2']);
    expect(
      rig.progress.published.where((p) => p.phase == SyncPhase.syncing),
      hasLength(1),
      reason: 'un solo ciclo para los tres',
    );
  });

  test('flush() salta la espera de lo encolado', () async {
    await rig.enqueue('r1');
    await rig.fire(SyncTriggerReason.jobEnqueued);
    await Future<void>.delayed(Duration.zero);
    expect(rig.transport.sent, isEmpty, reason: 'todavía esperando los 2 s');

    await rig.engine.flush();

    expect(await rig.stateOf('r1'), JobState.done);
    expect(rig.clock.pendingTasks, 0, reason: 'la espera no queda armada');
  });

  test('sin disparos y sin trabajo, el motor no hace nada solo', () async {
    await rig.enqueue('r1');
    await rig.advance(const Duration(hours: 6));

    expect(rig.transport.sent, isEmpty);
    expect(rig.clock.pendingTasks, 0, reason: 'sin timer periódico');
  });
}
