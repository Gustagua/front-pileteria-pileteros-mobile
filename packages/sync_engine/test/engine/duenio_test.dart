// T-13: los trabajos del usuario A no se envían con la sesión de B, y tampoco
// se borran.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

const _a = 'usuario-a';
const _b = 'usuario-b';

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig(user: _a));
  tearDown(() => rig.dispose());

  test('A encola sin señal, cierra sesión, entra B: lo de A no sale ni se '
      'pierde', () async {
    await rig.enqueue('rep-a', owner: _a);
    await rig.enqueue(
      'foto-a',
      owner: _a,
      type: JobType.photo,
      dependsOn: ['rep-a'],
    );
    rig.transport.script('rep-a', [
      const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
    ]);
    await rig.engine.syncNow();
    final antes = (await rig.store.get('rep-a'))!;

    rig.session.setUser(null);
    rig.session.setUser(_b);
    await rig.enqueue('rep-b', owner: _b);
    await rig.fire(SyncTriggerReason.sessionChanged);
    await rig.settle();
    expect(await rig.stateOf('rep-b'), JobState.done);
    rig.clock.advance(const Duration(days: 30));
    await rig.engine.purge();

    expect(rig.transport.sendsOf('rep-a'), 1, reason: 'solo el intento de A');
    expect(rig.transport.sendsOf('foto-a'), 0);
    expect(await rig.store.get('rep-b'), isNull, reason: 'lo hecho se purga');
    expect(await rig.store.get('rep-a'), antes, reason: 'quedó tal cual');
    expect(await rig.stateOf('foto-a'), JobState.pending);
  });

  test('cuando A vuelve, lo suyo sale y lo de B queda apartado', () async {
    await rig.enqueue('rep-a', owner: _a);
    await rig.enqueue('rep-b', owner: _b);
    rig.session.setUser(_b);
    await rig.engine.syncNow();
    expect(await rig.stateOf('rep-a'), JobState.pending);

    rig.session.setUser(_a);
    await rig.engine.syncNow();

    expect(await rig.stateOf('rep-a'), JobState.done);
    expect(rig.transport.sendsOf('rep-b'), 1, reason: 'B ya había salido');
  });

  test('los avisos cuentan solo lo del usuario actual', () async {
    await rig.enqueue('a1', owner: _a);
    await rig.enqueue('a2', owner: _a);
    await rig.enqueue('b1', owner: _b);

    rig.session.setUser(_b);

    expect((await rig.engine.progressNow()).pendingJobs, 1);
  });

  group('lo rechazado de A', () {
    setUp(() async {
      await rig.enqueue('rep-a', owner: _a);
      await rig.enqueue(
        'foto-a',
        owner: _a,
        type: JobType.photo,
        dependsOn: ['rep-a'],
      );
      rig.transport.script('rep-a', [
        const JobInvalid(error: JobError(code: 'X')),
      ]);
      await rig.engine.syncNow();
      rig.session.setUser(_b);
    });

    test('B no lo ve en la cola de error', () async {
      expect(await rig.engine.errorQueue(), isEmpty);
    });

    test('B no lo descarta: queda intacto, con lo que lo espera', () async {
      final removed = await rig.engine.discard(['rep-a', 'foto-a']);

      expect(removed, isEmpty);
      expect(await rig.stateOf('rep-a'), JobState.invalid);
      expect(await rig.stateOf('foto-a'), JobState.pending);
    });

    test('B no lo reencola', () async {
      await expectLater(
        rig.engine.requeue('rep-a'),
        throwsA(
          isA<SyncStoreError>().having(
            (e) => e.kind,
            'kind',
            SyncStoreErrorKind.notFound,
          ),
        ),
      );
      expect(await rig.stateOf('rep-a'), JobState.invalid);
    });

    test('sin sesión nadie descarta nada', () async {
      rig.session.setUser(null);

      expect(await rig.engine.discard(['rep-a']), isEmpty);
      expect(await rig.stateOf('rep-a'), JobState.invalid);
    });

    test(
      'A, al volver, sí lo descarta y arrastra a lo que lo esperaba',
      () async {
        rig.session.setUser(_a);

        expect(await rig.engine.discard(['rep-a']), ['rep-a', 'foto-a']);
      },
    );
  });

  test('la espera de un trabajo de A no arma temporizadores con la sesión de '
      'B', () async {
    await rig.enqueue('rep-a', owner: _a);
    rig.transport.script('rep-a', [
      const JobRetry(error: JobError(code: 'http_503')),
    ]);
    await rig.engine.syncNow();
    expect(rig.clock.pendingTasks, 1);

    rig.session.setUser(_b);
    await rig.engine.syncNow();

    expect(rig.clock.pendingTasks, 0);
    expect(rig.transport.sendsOf('rep-a'), 1);
  });
}
