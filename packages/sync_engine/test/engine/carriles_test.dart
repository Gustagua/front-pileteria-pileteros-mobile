// Los dos carriles con ciclo intercalado (SYNC-20c, T-15): primero lo listo del
// carril de datos y solo entonces UNA foto; después de cada foto se vuelve a
// mirar los datos.
//
// Una visita o las mediciones de un reporte nunca esperan detrás de los megas
// de las fotos de otro.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

JobResult _retry() => const JobRetry(error: JobError(code: 'http_503'));

List<String> _ids(EngineRig rig) => [
  for (final job in rig.transport.sent) job.id,
];

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  Future<void> photos(String prefix, int count) async {
    for (var i = 1; i <= count; i++) {
      await rig.enqueue('$prefix$i', type: JobType.photo);
    }
  }

  group('datos antes que fotos', () {
    test(
      'un dato encolado después de las fotos sale antes que todas ellas',
      () async {
        await photos('foto', 3);
        await rig.enqueue('reporte');

        await rig.engine.syncNow();

        expect(_ids(rig), ['reporte', 'foto1', 'foto2', 'foto3']);
      },
    );

    test('cada carril conserva su orden de secuencia', () async {
      await rig.enqueue('f1', type: JobType.photo);
      await rig.enqueue('d1');
      await rig.enqueue('f2', type: JobType.photo);
      await rig.enqueue('d2', type: JobType.product);
      await rig.enqueue('d3', type: JobType.visitEntry);

      await rig.engine.syncNow();

      expect(_ids(rig), ['d1', 'd2', 'd3', 'f1', 'f2']);
    });

    test('T-15: un dato encolado durante una tanda de fotos sale antes que la '
        'foto siguiente', () async {
      await photos('foto', 3);
      rig.transport.hold('foto1');

      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      expect(_ids(rig), ['foto1'], reason: 'la primera foto está en el aire');

      // Mientras sube la foto 1 el piletero registra una visita.
      await rig.enqueue('entrada', type: JobType.visitEntry);
      rig.transport.release('foto1');
      await cycle;

      expect(_ids(rig), ['foto1', 'entrada', 'foto2', 'foto3']);
    });

    test('varios datos encolados durante una foto salen todos antes de la '
        'foto siguiente', () async {
      await photos('foto', 2);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      await rig.enqueue('rep');
      await rig.enqueue('prod', type: JobType.product);
      await rig.enqueue('entrada', type: JobType.visitEntry);
      rig.transport.release('foto1');
      await cycle;

      expect(_ids(rig), ['foto1', 'rep', 'prod', 'entrada', 'foto2']);
    });

    test('lo que una foto destraba sale antes que la foto siguiente', () async {
      // «Primero las fotos»: el reporte espera a la foto 1.
      await rig.enqueue('foto1', type: JobType.photo);
      await rig.enqueue('foto2', type: JobType.photo);
      await rig.enqueue('reporte', dependsOn: ['foto1']);

      await rig.engine.syncNow();

      expect(_ids(rig), ['foto1', 'reporte', 'foto2']);
    });

    test(
      'un dato que espera su turno no frena las fotos, y vuelve solo',
      () async {
        await rig.enqueue('rep');
        await photos('foto', 2);
        rig.transport.script('rep', [_retry()]);

        await rig.engine.syncNow();
        expect(_ids(rig), ['rep', 'foto1', 'foto2']);
        expect(await rig.stateOf('rep'), JobState.pending);

        await rig.advance(const Duration(seconds: 15));
        expect(await rig.stateOf('rep'), JobState.done);
      },
    );

    test(
      'una foto con falla pasajera no frena los datos ni las otras fotos',
      () async {
        await photos('foto', 3);
        await rig.enqueue('rep');
        rig.transport.script('foto1', [_retry()]);

        await rig.engine.syncNow();

        expect(_ids(rig), ['rep', 'foto1', 'foto2', 'foto3']);
        expect(await rig.stateOf('foto1'), JobState.pending);
        expect(await rig.stateOf('foto2'), JobState.done);
        expect(await rig.stateOf('foto3'), JobState.done);
      },
    );

    test(
      'una foto inválida deja esperando solo a lo que depende de ella',
      () async {
        await rig.enqueue('foto1', type: JobType.photo);
        await rig.enqueue('foto2', type: JobType.photo);
        await rig.enqueue('rep', dependsOn: ['foto1']);
        await rig.enqueue('otro');
        rig.transport.script('foto1', [
          const JobInvalid(error: JobError(code: 'archivo_inexistente')),
        ]);

        await rig.engine.syncNow();

        expect(await rig.stateOf('foto1'), JobState.invalid);
        expect(await rig.stateOf('foto2'), JobState.done);
        expect(await rig.stateOf('otro'), JobState.done);
        expect(await rig.stateOf('rep'), JobState.pending);
      },
    );
  });

  group('la red y el cierre del ciclo', () {
    test('sin red en un dato, el ciclo corta: las fotos no lo pasan por '
        'encima', () async {
      await photos('foto', 2);
      await rig.enqueue('rep');
      rig.transport.script('rep', [
        const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
      ]);

      final outcome = await rig.engine.syncNow();

      expect(_ids(rig), ['rep']);
      expect(outcome.failure, isA<JobRetry>());
      expect(await rig.stateOf('rep'), JobState.pending);
      expect(await rig.stateOf('foto1'), JobState.pending);

      await rig.fire(SyncTriggerReason.networkRestored);
      await rig.settle();
      expect(_ids(rig), ['rep', 'rep', 'foto1', 'foto2']);
    });

    test('sin red en una foto, el ciclo corta; al volver, los datos que '
        'entraron en el medio salen primero', () async {
      await photos('foto', 2);
      rig.transport.script('foto1', [
        const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
      ]);

      await rig.engine.syncNow();
      await rig.enqueue('entrada', type: JobType.visitEntry);
      await rig.fire(SyncTriggerReason.networkRestored);
      await rig.settle();

      expect(_ids(rig), ['foto1', 'entrada', 'foto1', 'foto2']);
    });

    test('al pasar a segundo plano, flush() saca los datos antes que la foto '
        'que sigue', () async {
      await photos('foto', 2);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      // Se encola un dato y la app se va a segundo plano: no puede esperar los
      // 2 s de agrupar.
      await rig.enqueue('rep');
      await rig.fire(SyncTriggerReason.jobEnqueued);
      final flushing = rig.engine.flush();
      rig.transport.release('foto1');
      await cycle;
      await flushing;

      expect(_ids(rig), ['foto1', 'rep', 'foto2']);
    });

    test('un 429 en una foto frena todo, también los datos', () async {
      await photos('foto', 1);
      await rig.enqueue('rep');
      rig.transport.script('rep', [const JobDone()]);
      rig.transport.script('foto1', [
        const JobThrottled(retryAfter: Duration(seconds: 20)),
      ]);

      final outcome = await rig.engine.syncNow();
      await rig.enqueue('prod', type: JobType.product);
      final second = await rig.engine.syncNow();

      expect(_ids(rig), ['rep', 'foto1']);
      expect(outcome.failure, isA<JobThrottled>());
      expect(second.throttledUntil, isNotNull);
      expect(await rig.stateOf('prod'), JobState.pending);

      await rig.advance(const Duration(seconds: 20));
      expect(await rig.stateOf('prod'), JobState.done);
    });
  });

  test('el carril es el del trabajo, no el del tipo: un dato marcado como '
      'foto sale con las fotos', () async {
    await rig.store.enqueue(
      NewJob(
        id: 'raro',
        type: JobType.report,
        lane: JobLane.photos,
        ownerId: kUser,
        createdAt: rig.clock.now(),
      ),
    );
    await rig.enqueue('rep');

    await rig.engine.syncNow();

    expect(_ids(rig), ['rep', 'raro']);
  });
}
