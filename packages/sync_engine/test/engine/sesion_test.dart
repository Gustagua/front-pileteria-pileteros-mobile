// Qué hace el motor cuando la sesión deja de andar (portado de Colportores:
// sesion_test).
//
// El 401 es transitorio y eso no se discute: los trabajos quedan en `pending` y
// no se pierde un reporte. Lo que hay que cubrir es lo otro: que no sea
// silencioso (con la renovación rota, el piletero reintentaría para siempre sin
// que nada se lo diga).

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  test('un 401 no invalida el reporte: la sesión es nuestra, el dato es del '
      'piletero', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [const JobNeedsSession()]);

    final outcome = await rig.engine.syncNow();

    expect(outcome.failure, isA<JobNeedsSession>());
    expect(
      await rig.withState(JobState.invalid),
      isEmpty,
      reason:
          'mandar a la cola de error un reporte bueno porque el token '
          'venció lo esconde detrás de un «reintentar» que el piletero no '
          'tiene por qué entender',
    );
    final job = (await rig.store.get('r1'))!;
    expect(job.state, JobState.pending);
    expect(job.attempts, 0, reason: 'sin sesión no gasta intentos');
  });

  test('pero deja de ser silencioso: el aviso dice que hace falta sesión y '
      'desde cuándo', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [const JobNeedsSession()]);
    final at = rig.clock.now();

    await rig.engine.syncNow();

    expect(rig.engine.unauthorizedSince, at);
    expect(
      rig.progress.latest!.phase,
      SyncPhase.needsSession,
      reason:
          'sin esto la pantalla dice «sincronizando» toda la jornada y '
          'la cola no baja nunca',
    );
    expect(rig.progress.latest!.pendingJobs, 1);
  });

  test('interesa desde cuándo, no la última vez', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [
      const JobNeedsSession(),
      const JobNeedsSession(),
    ]);
    await rig.engine.syncNow();
    final first = rig.engine.unauthorizedSince;

    rig.clock.advance(const Duration(minutes: 3));
    await rig.engine.syncNow();

    expect(
      rig.engine.unauthorizedSince,
      first,
      reason:
          'es el dato con el que la app decide si ya vale la pena '
          'molestar al piletero',
    );
  });

  test('un ciclo que funciona lo limpia', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [const JobNeedsSession()]);
    await rig.engine.syncNow();
    expect(rig.engine.unauthorizedSince, isNotNull);

    // La renovación anduvo y el token nuevo sirve.
    await rig.engine.syncNow();

    expect(rig.engine.unauthorizedSince, isNull);
    expect(rig.progress.latest!.phase, SyncPhase.idle);
    expect(await rig.stateOf('r1'), JobState.done);
  });

  test(
    'quedarse sin red no lo limpia: no saber no es saber que anda',
    () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [
        const JobNeedsSession(),
        const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
      ]);
      await rig.engine.syncNow();
      final since = rig.engine.unauthorizedSince;
      expect(since, isNotNull);

      await rig.engine.syncNow();

      expect(
        rig.engine.unauthorizedSince,
        since,
        reason:
            'si la falta de red lo limpiara, el aviso aparecería y '
            'desaparecería cada vez que el piletero entra y sale de cobertura',
      );
    },
  );

  test(
    'otra falla del servidor no lo enciende: no toda falla es de sesión',
    () async {
      await rig.enqueue('r1');
      rig.transport.script('r1', [
        const JobRetry(error: JobError(code: 'http_500')),
      ]);

      await rig.engine.syncNow();

      expect(rig.engine.unauthorizedSince, isNull);
      expect(rig.progress.latest!.phase, SyncPhase.idle);
    },
  );

  group('sin usuario con sesión', () {
    test('no sale nada y la cola queda en «necesita iniciar sesión»', () async {
      final out = EngineRig(user: null);
      await out.enqueue('r1');

      final outcome = await out.engine.syncNow();

      expect(outcome.failure, isA<JobNeedsSession>());
      expect(out.transport.sent, isEmpty);
      expect(out.progress.latest!.phase, SyncPhase.needsSession);
      expect(await out.stateOf('r1'), JobState.pending);
      await out.dispose();
    });

    test('al iniciar sesión, un disparo sube lo que esperaba', () async {
      final out = EngineRig(user: null);
      await out.enqueue('r1');
      await out.engine.syncNow();

      out.session.setUser(kUser);
      out.triggers.fire(SyncTriggerReason.sessionChanged);
      await out.settle();

      expect(await out.stateOf('r1'), JobState.done);
      expect(out.progress.latest!.phase, SyncPhase.idle);
      await out.dispose();
    });
  });

  group('dueño', () {
    test(
      'solo sale lo del usuario actual: lo de otro queda apartado',
      () async {
        await rig.enqueue('mio');
        await rig.enqueue('ajeno', owner: 'u2');

        await rig.engine.syncNow();

        expect(await rig.stateOf('mio'), JobState.done);
        expect(await rig.stateOf('ajeno'), JobState.pending);
        expect(rig.transport.sendsOf('ajeno'), 0);
      },
    );

    test(
      'si la sesión se cierra a mitad del ciclo, no sale nada más',
      () async {
        await rig.enqueue('r1');
        await rig.enqueue('r2');
        rig.transport.respondWith((job) {
          if (job.id == 'r1') rig.session.setUser(null);
          return const JobDone();
        });

        final outcome = await rig.engine.syncNow();

        expect(await rig.stateOf('r1'), JobState.done);
        expect(await rig.stateOf('r2'), JobState.pending);
        expect(outcome.failure, isA<JobNeedsSession>());
      },
    );
  });
}
