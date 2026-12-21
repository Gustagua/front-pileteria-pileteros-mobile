// T-15: dependencias declaradas al encolar y orden por secuencia local.
// La salida no sale antes que su entrada aunque el reloj del teléfono
// retroceda, y un trabajo inválido frena solo a los que dependen de él.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

JobInvalid _invalid() => const JobInvalid(error: JobError(code: 'X'));

JobRetry _retry() => const JobRetry(error: JobError(code: 'http_503'));

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  /// Encola con una hora de creación que elige el test (el reloj del teléfono
  /// puede haber retrocedido entre una cosa y otra).
  Future<SyncJob> enqueueAt(
    String id,
    DateTime createdAt, {
    JobType type = JobType.report,
    List<String> dependsOn = const [],
  }) => rig.store.enqueue(
    NewJob(
      id: id,
      type: type,
      ownerId: kUser,
      createdAt: createdAt,
      dependsOn: dependsOn,
    ),
  );

  group('orden por secuencia, no por reloj', () {
    test(
      'sale en el orden en que se encoló aunque las horas digan otra cosa',
      () async {
        final noon = DateTime.utc(2026, 12, 20, 12);
        await enqueueAt('primero', noon);
        await enqueueAt('segundo', noon.subtract(const Duration(hours: 3)));
        await enqueueAt('tercero', noon.add(const Duration(hours: 9)));

        await rig.engine.syncNow();

        expect(rig.transport.sent.map((j) => j.id), [
          'primero',
          'segundo',
          'tercero',
        ]);
      },
    );

    test(
      'la salida no sale antes que su entrada aunque el reloj retroceda',
      () async {
        final noon = DateTime.utc(2026, 12, 20, 12);
        // Entrada a las 12:00 sin señal. Vuelve la hora automática y el teléfono
        // retrocede 3 horas: la salida queda con una hora anterior a la entrada.
        await enqueueAt('entrada', noon, type: JobType.visitEntry);
        rig.clock.advance(const Duration(hours: -3));
        await enqueueAt(
          'salida',
          noon.subtract(const Duration(hours: 3)),
          type: JobType.visitExit,
          dependsOn: ['entrada'],
        );
        rig.transport.script('entrada', [
          const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
        ]);

        await rig.engine.syncNow();
        expect(rig.transport.sendsOf('salida'), 0);

        await rig.fire(SyncTriggerReason.networkRestored);
        await rig.settle();

        expect(rig.transport.sent.map((j) => j.id), [
          'entrada',
          'entrada',
          'salida',
        ]);
        expect(await rig.stateOf('salida'), JobState.done);
      },
    );

    test(
      'la salida espera a su entrada aunque la entrada falle varias veces',
      () async {
        await rig.enqueue('entrada', type: JobType.visitEntry);
        await rig.enqueue(
          'salida',
          type: JobType.visitExit,
          dependsOn: ['entrada'],
        );
        rig.transport.script('entrada', [_retry(), _retry(), _retry()]);

        await rig.engine.syncNow();
        await rig.advance(const Duration(seconds: 15));
        await rig.advance(const Duration(seconds: 30));
        expect(rig.transport.sendsOf('salida'), 0);

        await rig.advance(const Duration(minutes: 1));

        expect(rig.transport.sent.map((j) => j.id), [
          'entrada',
          'entrada',
          'entrada',
          'entrada',
          'salida',
        ]);
      },
    );
  });

  group('un inválido frena solo a los que dependen de él', () {
    test('no frena a los hermanos ni al reporte siguiente', () async {
      await rig.enqueue('rep-1');
      await rig.enqueue('foto-1a', type: JobType.photo, dependsOn: ['rep-1']);
      await rig.enqueue('foto-1b', type: JobType.photo, dependsOn: ['rep-1']);
      await rig.enqueue('prod-1', type: JobType.product, dependsOn: ['rep-1']);
      await rig.enqueue('rep-2');
      await rig.enqueue('foto-2a', type: JobType.photo, dependsOn: ['rep-2']);
      rig.transport.script('rep-1', [_invalid()]);

      await rig.engine.syncNow();

      expect(await rig.stateOf('rep-1'), JobState.invalid);
      for (final id in ['foto-1a', 'foto-1b', 'prod-1']) {
        expect(await rig.stateOf(id), JobState.pending, reason: id);
        expect(rig.transport.sendsOf(id), 0, reason: id);
      }
      expect(await rig.stateOf('rep-2'), JobState.done);
      expect(await rig.stateOf('foto-2a'), JobState.done);
    });

    test(
      'una foto inválida no frena a las otras fotos ni a los productos',
      () async {
        await rig.enqueue('rep');
        await rig.enqueue('foto-a', type: JobType.photo, dependsOn: ['rep']);
        await rig.enqueue('foto-b', type: JobType.photo, dependsOn: ['rep']);
        await rig.enqueue('prod', type: JobType.product, dependsOn: ['rep']);
        rig.transport.script('foto-a', [_invalid()]);

        await rig.engine.syncNow();

        expect(await rig.stateOf('foto-a'), JobState.invalid);
        expect(await rig.stateOf('foto-b'), JobState.done);
        expect(await rig.stateOf('prod'), JobState.done);
      },
    );

    test(
      'lo que espera a un inválido espera en cadena, hasta el último',
      () async {
        await rig.enqueue('a');
        await rig.enqueue('b', dependsOn: ['a']);
        await rig.enqueue('c', dependsOn: ['b']);
        rig.transport.script('a', [_invalid()]);

        await rig.engine.syncNow();
        await rig.engine.syncNow();

        expect(rig.transport.sent.map((j) => j.id), ['a']);
        expect(await rig.stateOf('b'), JobState.pending);
        expect(await rig.stateOf('c'), JobState.pending);
      },
    );

    test('al reintentarlo y salir, los que esperaban salen: primero el dato, '
        'después la foto', () async {
      await rig.enqueue('rep');
      await rig.enqueue('foto', type: JobType.photo, dependsOn: ['rep']);
      await rig.enqueue('prod', type: JobType.product, dependsOn: ['rep']);
      rig.transport.script('rep', [_invalid()]);
      await rig.engine.syncNow();

      await rig.engine.requeue('rep');
      await rig.engine.syncNow();

      expect(rig.transport.sent.map((j) => j.id), [
        'rep',
        'rep',
        'prod',
        'foto',
      ]);
    });
  });

  group('descartar arrastra a los dependientes', () {
    test('en cadena: lo que espera a lo que espera al descartado', () async {
      await rig.enqueue('a');
      await rig.enqueue('b', dependsOn: ['a']);
      await rig.enqueue('c', dependsOn: ['b']);
      await rig.enqueue('aparte');
      rig.transport.script('a', [_invalid()]);
      await rig.engine.syncNow();

      final removed = await rig.engine.discard(['a']);

      expect(removed, ['a', 'b', 'c']);
      expect(await rig.store.get('aparte'), isNotNull);
      expect(rig.progress.latest!.pendingJobs, 0);
    });

    test(
      'un reporte descarta sus fotos y productos, no los del otro',
      () async {
        await rig.enqueue('rep-1');
        await rig.enqueue('foto-1', type: JobType.photo, dependsOn: ['rep-1']);
        await rig.enqueue(
          'prod-1',
          type: JobType.product,
          dependsOn: ['rep-1'],
        );
        await rig.enqueue('rep-2');
        await rig.enqueue('foto-2', type: JobType.photo, dependsOn: ['rep-2']);
        rig.transport
          ..script('rep-1', [_invalid()])
          ..script('rep-2', [_retry()]);
        await rig.engine.syncNow();

        final removed = await rig.engine.discard(['rep-1']);

        expect(removed, ['rep-1', 'foto-1', 'prod-1']);
        expect(await rig.store.get('rep-2'), isNotNull);
        expect(await rig.store.get('foto-2'), isNotNull);
      },
    );
  });
}
