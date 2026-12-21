// La bajada de catálogos dentro del ciclo (SYNC-28): una tarea que corre
// después de subir, con los mismos disparadores.

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

final class _Task implements SyncCycleTask {
  final List<SyncCycleContext> calls = [];
  final List<String> log;
  Object? failWith;
  Completer<void>? hold;

  _Task(this.log);

  @override
  Future<void> run(SyncCycleContext context) async {
    calls.add(context);
    log.add('baja');
    final gate = hold;
    if (gate != null) await gate.future;
    final error = failWith;
    if (error != null) throw error;
  }
}

void main() {
  late List<String> log;
  late _Task task;
  late List<Object> errors;
  late EngineRig rig;

  setUp(() {
    log = [];
    errors = [];
    task = _Task(log);
    rig = EngineRig(
      cycleTasks: [task],
      onError: (error, _) => errors.add(error),
    );
    rig.transport.respondWith((job) {
      log.add('sube ${job.id}');
      return const JobDone();
    });
  });
  tearDown(() => rig.dispose());

  test(
    'corre después de subir, con el usuario y el disparo del ciclo',
    () async {
      await rig.enqueue('a');
      await rig.enqueue('b');

      await rig.engine.syncNow();

      expect(log, ['sube a', 'sube b', 'baja']);
      expect(task.calls.single.ownerId, kUser);
      expect(task.calls.single.reason, SyncTriggerReason.manual);
      expect(task.calls.single.isUrgent, isTrue);
    },
  );

  test('corre también sin nada para subir, con cada disparo', () async {
    await rig.fire(SyncTriggerReason.appResumed);
    await rig.settle();
    await rig.fire(SyncTriggerReason.networkRestored);
    await rig.settle();

    expect(task.calls.map((c) => c.reason), [
      SyncTriggerReason.appResumed,
      SyncTriggerReason.networkRestored,
    ]);
    expect(task.calls.any((c) => c.isUrgent), isFalse);
  });

  test('no corre si la subida se cortó por falta de red', () async {
    await rig.enqueue('a');
    rig.transport.script('a', [
      const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
    ]);

    await rig.engine.syncNow();

    expect(task.calls, isEmpty);
  });

  test('no corre si el servidor dice 401 ni si frena con 429', () async {
    await rig.enqueue('a');
    rig.transport.script('a', [const JobNeedsSession()]);
    await rig.engine.syncNow();
    expect(task.calls, isEmpty);

    await rig.enqueue('b');
    rig.transport.script('b', [const JobThrottled()]);
    await rig.engine.syncNow();
    expect(task.calls, isEmpty);
  });

  test('un trabajo que falla solo él no impide la bajada', () async {
    await rig.enqueue('a');
    rig.transport.script('a', [
      const JobRetry(error: JobError(code: 'http_503')),
    ]);

    await rig.engine.syncNow();

    expect(task.calls, hasLength(1));
  });

  test('si la tarea revienta, se informa y el ciclo termina igual', () async {
    await rig.enqueue('a');
    task.failWith = StateError('sin sesión');

    final outcome = await rig.engine.syncNow();

    expect(outcome.sent, 1);
    expect(await rig.stateOf('a'), JobState.done);
    expect(errors.single, isA<StateError>());
    // El motor sigue vivo: el próximo ciclo vuelve a darle el turno.
    task.failWith = null;
    await rig.engine.syncNow();
    expect(task.calls, hasLength(2));
  });

  test('sin sesión no se llama a la tarea', () async {
    rig.session.setUser(null);

    await rig.engine.syncNow();

    expect(task.calls, isEmpty);
  });

  test('un ciclo cortado no corre la tarea', () async {
    rig.engine.interrupt();

    await rig.engine.syncNow();

    expect(task.calls, isEmpty);
  });

  test('un disparo durante la bajada queda anotado y corre otro ciclo al '
      'terminar, sin dos bajadas en paralelo', () async {
    task.hold = Completer<void>();
    final first = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);
    expect(task.calls, hasLength(1));

    await rig.fire(SyncTriggerReason.networkRestored);
    expect(task.calls, hasLength(1));

    task.hold!.complete();
    await first;
    await rig.settle();

    expect(task.calls, hasLength(2));
  });
}
