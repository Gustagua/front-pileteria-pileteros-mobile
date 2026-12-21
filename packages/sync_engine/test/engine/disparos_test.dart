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
    // Un ciclo = un aviso de arranque con los tres pendientes y un aviso de
    // cierre. Tres ciclos de a uno habrían dejado tres cierres.
    expect(
      rig.progress.published.where(
        (p) =>
            p.phase == SyncPhase.syncing &&
            p.active == null &&
            p.pendingJobs == 3,
      ),
      hasLength(1),
      reason: 'un solo ciclo para los tres',
    );
    expect(
      rig.progress.published.where((p) => p.phase == SyncPhase.idle),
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

  group('la sesión', () {
    test('iniciar sesión despierta al motor: lo pendiente de ese usuario sale',
        () async {
      final sinSesion = EngineRig(user: null);
      await sinSesion.enqueue('r1');
      await sinSesion.settle();
      expect(sinSesion.transport.sent, isEmpty);

      sinSesion.session.setUser(kUser);
      await sinSesion.settle();

      expect(await sinSesion.stateOf('r1'), JobState.done);
      await sinSesion.dispose();
    });

    test('un cambio de usuario manda lo del nuevo y deja intacto lo del '
        'anterior', () async {
      await rig.enqueue('mio');
      await rig.enqueue('de-otro', owner: 'u2');

      rig.session.setUser('u2');
      await rig.settle();

      expect(rig.transport.sent.map((j) => j.id), ['de-otro']);
      expect(await rig.stateOf('mio'), JobState.pending);
    });

    test('cerrar la sesión no dispara nada', () async {
      await rig.enqueue('r1');

      rig.session.setUser(null);
      await rig.settle();

      expect(rig.transport.sent, isEmpty);
    });

    test('una sesión que se inicia durante un ciclo corre uno más al '
        'terminar', () async {
      await rig.enqueue('r1');
      rig.transport.hold('r1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      await rig.enqueue('r2');
      rig.session.setUser('u1-renovada');
      await rig.enqueue('r3', owner: 'u1-renovada');
      rig.transport.release('r1');
      await cycle;
      await rig.settle();

      expect(await rig.stateOf('r3'), JobState.done);
    });
  });
}
