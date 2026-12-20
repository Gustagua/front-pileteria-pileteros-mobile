// El piletero tiene que poder ver qué quedó en error y qué hacer (portado de
// Colportores: cola_de_error_test).
//
// El aviso da los contadores para el banner; `errorQueue()` da la lista para la
// pantalla. Sin la segunda, `requeue(id)` es inalcanzable: la app no tiene de
// dónde sacar el id.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

JobInvalid _invalid(String code, [String message = '']) => JobInvalid(
  error: JobError(code: code, message: message),
);

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  test('trae lo que la pantalla necesita mostrar', () async {
    await rig.enqueue('mala');
    await rig.enqueue('buena', type: JobType.visitEntry);
    rig.transport.script('mala', [
      _invalid('PRODUCTO_INEXISTENTE', 'El producto ya no existe'),
    ]);

    final outcome = await rig.engine.syncNow();

    expect(outcome.invalidated, 1);
    expect(
      outcome.sent,
      1,
      reason: 'un rechazo no corta el ciclo: lo que sigue sale igual',
    );
    final failed = await rig.engine.errorQueue();
    expect(failed, hasLength(1));
    final job = failed.single;
    expect(job.id, 'mala');
    expect(job.lastError!.code, 'PRODUCTO_INEXISTENTE');
    expect(job.lastError!.message, 'El producto ya no existe');
    expect(
      job.payload['id'],
      'mala',
      reason: 'la app muestra de qué reporte se trata, no un id opaco',
    );
  });

  test('un rechazo no se reintenta solo', () async {
    await rig.enqueue('mala');
    rig.transport.script('mala', [_invalid('CAMPANIA_CERRADA')]);
    await rig.engine.syncNow();

    await rig.engine.syncNow();
    await rig.engine.trigger(SyncTriggerReason.appResumed);

    expect(
      rig.transport.sendsOf('mala'),
      1,
      reason: 'lo que el servidor nunca va a aceptar espera al piletero',
    );
  });

  test('el id que trae es el que acepta requeue()', () async {
    await rig.enqueue('r1');
    rig.transport.script('r1', [_invalid('CAMPANIA_CERRADA')]);
    await rig.engine.syncNow();

    // El piletero corrige el dato en la app y toca «reintentar».
    final job = (await rig.engine.errorQueue()).single;
    await rig.engine.requeue(job.id);
    final requeued = (await rig.store.get('r1'))!;
    expect(requeued.state, JobState.pending);
    expect(requeued.lastError, isNull, reason: 'requeue limpia el error');
    await rig.engine.syncNow();

    expect(await rig.engine.errorQueue(), isEmpty);
    expect(await rig.stateOf('r1'), JobState.done);
  });

  test(
    'un trabajo pendiente o enviado no aparece en la cola de error',
    () async {
      await rig.enqueue('r1');
      expect(await rig.engine.errorQueue(), isEmpty, reason: 'todavía pending');

      await rig.engine.syncNow();
      expect(await rig.engine.errorQueue(), isEmpty, reason: 'ya done');
    },
  );

  test('los contadores del aviso y la lista dicen lo mismo', () async {
    for (var i = 0; i < 3; i++) {
      await rig.enqueue('r$i');
      rig.transport.script('r$i', [_invalid('X')]);
    }

    await rig.engine.syncNow();

    expect(rig.progress.latest!.invalidJobs, 3);
    expect(rig.progress.latest!.isAllSent, isFalse);
    expect(await rig.engine.errorQueue(), hasLength(3));
  });

  test('la cola de error es del usuario actual', () async {
    await rig.enqueue('mio');
    rig.transport.script('mio', [_invalid('X')]);
    await rig.engine.syncNow();
    await rig.enqueue('ajeno', owner: 'u2');
    await rig.store.claimReady(ownerId: 'u2', now: rig.clock.now());
    await rig.store.markInvalid('ajeno', error: const JobError(code: 'Y'));

    expect((await rig.engine.errorQueue()).map((j) => j.id), ['mio']);
    rig.session.setUser(null);
    expect(await rig.engine.errorQueue(), isEmpty);
  });

  group('reintentar todos', () {
    test('devuelve a la cola todos los rechazados y cuenta cuántos', () async {
      for (var i = 0; i < 3; i++) {
        await rig.enqueue('r$i');
        rig.transport.script('r$i', [_invalid('X')]);
      }
      await rig.engine.syncNow();

      final n = await rig.engine.requeueAllInvalid();

      expect(n, 3);
      expect(await rig.engine.errorQueue(), isEmpty);
      expect(await rig.withState(JobState.pending), hasLength(3));
      expect(
        rig.transport.sent,
        hasLength(3),
        reason: 'no dispara un ciclo: la pantalla sigue con «Sincronizar»',
      );

      await rig.engine.syncNow();
      expect(await rig.withState(JobState.done), hasLength(3));
    });

    test(
      'uno que el servidor vuelve a rechazar vuelve a la cola de error',
      () async {
        await rig.enqueue('r1');
        rig.transport.script('r1', [_invalid('X'), _invalid('X', 'otra vez')]);
        await rig.engine.syncNow();
        await rig.engine.requeueAllInvalid();
        await rig.engine.syncNow();

        final failed = await rig.engine.errorQueue();
        expect(failed.single.lastError!.message, 'otra vez');
      },
    );

    test('sin rechazados devuelve cero', () async {
      expect(await rig.engine.requeueAllInvalid(), 0);
    });
  });

  group('descartar', () {
    test(
      'saca el rechazado para siempre y arrastra a lo que lo esperaba',
      () async {
        await rig.enqueue('reporte');
        await rig.enqueue('foto', type: JobType.photo, dependsOn: ['reporte']);
        await rig.enqueue('otro');
        rig.transport.script('reporte', [_invalid('X')]);
        await rig.engine.syncNow();

        final removed = await rig.engine.discard(['reporte']);

        expect(removed, ['reporte', 'foto']);
        expect(await rig.store.get('reporte'), isNull);
        expect(await rig.store.get('foto'), isNull);
        expect(await rig.stateOf('otro'), JobState.done);
        expect(rig.progress.latest!.invalidJobs, 0);
        expect(rig.progress.latest!.pendingJobs, 0);
      },
    );

    test('lo que no está rechazado no se descarta', () async {
      await rig.enqueue('r1');

      final removed = await rig.engine.discard(['r1', 'no-existe']);

      expect(removed, isEmpty);
      expect(await rig.stateOf('r1'), JobState.pending);
    });
  });

  test(
    'un rechazo deja esperando a los que dependen de él, no a los demás',
    () async {
      await rig.enqueue('reporte');
      await rig.enqueue('foto', type: JobType.photo, dependsOn: ['reporte']);
      await rig.enqueue('otro');
      rig.transport.script('reporte', [_invalid('X')]);

      await rig.engine.syncNow();

      expect(await rig.stateOf('foto'), JobState.pending);
      expect(rig.transport.sendsOf('foto'), 0);
      expect(await rig.stateOf('otro'), JobState.done);
    },
  );
}
