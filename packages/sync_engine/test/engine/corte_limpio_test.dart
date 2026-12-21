// El corte limpio al salir de la app (SYNC-31, M-38b): cuando vence la prórroga
// de iOS, lo que estaba viajando queda `pendiente` (nunca `en vuelo`), sin
// gastar un intento, y no sale nada más hasta que la app vuelve.
//
// Y al salir los datos van primero: un dato que entra mientras sube una foto
// sale antes que la foto siguiente.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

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

  group('si vence la prórroga, el trabajo queda pendiente', () {
    test('la foto en el aire vuelve a pendiente, no queda en vuelo', () async {
      await photos('foto', 2);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      expect(await rig.stateOf('foto1'), JobState.inFlight);

      rig.engine.interrupt();
      await cycle;

      expect(await rig.stateOf('foto1'), JobState.pending);
      expect(await rig.withState(JobState.inFlight), isEmpty);
    });

    test('el corte no gasta un intento ni deja un error', () async {
      await photos('foto', 1);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      rig.engine.interrupt();
      await cycle;

      final job = (await rig.store.get('foto1'))!;
      expect(job.attempts, 0);
      expect(job.lastError, isNull);
      expect(job.nextAttemptAt, isNull, reason: 'sale apenas vuelva la app');
    });

    test('no sale ningún trabajo más después del corte', () async {
      await photos('foto', 3);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      rig.engine.interrupt();
      await cycle;

      expect(_ids(rig), ['foto1']);
      expect(await rig.withState(JobState.pending), hasLength(3));
    });

    test('lo que llegue del envío cortado se ignora, aunque termine bien', () async {
      await photos('foto', 1);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      rig.engine.interrupt();
      await cycle;
      rig.transport.release('foto1');
      await Future<void>.delayed(Duration.zero);

      expect(await rig.stateOf('foto1'), JobState.pending);
    });

    test('un envío cortado que después revienta no rompe nada', () async {
      await photos('foto', 1);
      rig.transport.hold('foto1');
      rig.transport.respondWith((_) => throw StateError('socket cerrado'));
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      rig.engine.interrupt();
      await cycle;
      rig.transport.release('foto1');
      await Future<void>.delayed(Duration.zero);

      expect(await rig.stateOf('foto1'), JobState.pending);
    });

    test('cortar dos veces es lo mismo que cortar una', () async {
      await photos('foto', 1);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      rig.engine
        ..interrupt()
        ..interrupt();
      await cycle;

      expect(await rig.stateOf('foto1'), JobState.pending);
    });

    test('cortar sin nada en el aire no rompe ni deja trabajo en vuelo', () async {
      await photos('foto', 1);
      rig.engine.interrupt();

      final outcome = await rig.engine.syncNow();

      expect(outcome.skipped, isTrue);
      expect(_ids(rig), isEmpty);
      expect(await rig.stateOf('foto1'), JobState.pending);
    });
  });

  group('mientras está cortado', () {
    test('los disparos y «sincronizar ahora» no arrancan ciclos', () async {
      await rig.enqueue('reporte');
      rig.engine.interrupt();

      await rig.fire(SyncTriggerReason.networkRestored);
      await rig.advance(const Duration(seconds: 3));
      final manual = await rig.engine.syncNow();

      expect(manual.skipped, isTrue);
      expect(_ids(rig), isEmpty);
    });

    test('al volver (resume) lo cortado sale completo, una sola vez', () async {
      await photos('foto', 2);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      rig.engine.interrupt();
      await cycle;
      rig.transport.release('foto1');

      rig.engine.resume();
      await rig.engine.syncNow();

      expect(await rig.withState(JobState.done), hasLength(2));
      expect(await rig.withState(JobState.pending), isEmpty);
      expect(rig.transport.sendsOf('foto1'), 2, reason: 'repetida, no perdida');
      expect(rig.transport.sendsOf('foto2'), 1);
    });

    test('un ciclo después de resume() no queda cortado', () async {
      await rig.enqueue('reporte');
      rig.engine
        ..interrupt()
        ..resume();

      final outcome = await rig.engine.syncNow();

      expect(outcome.sent, 1);
    });
  });

  group('al salir, los datos salen antes que la foto siguiente', () {
    test('un dato que entra mientras sube una foto sale antes que la '
        'siguiente, aunque la app ya se haya ido', () async {
      await photos('foto', 3);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      // El piletero cierra un reporte y sale de la app: la app llama flush().
      await rig.enqueue('reporte');
      await rig.fire(SyncTriggerReason.jobEnqueued);
      final flushed = rig.engine.flush();
      rig.transport.release('foto1');
      await flushed;
      await cycle;

      expect(_ids(rig), ['foto1', 'reporte', 'foto2', 'foto3']);
    });

    test('con la prórroga cortada a mitad, el dato ya salió y las fotos que '
        'faltan quedan pendientes', () async {
      await photos('foto', 3);
      await rig.enqueue('reporte');
      rig.transport.hold('foto2');

      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      rig.engine.interrupt();
      await cycle;

      expect(await rig.stateOf('reporte'), JobState.done);
      expect(await rig.stateOf('foto1'), JobState.done);
      expect(await rig.stateOf('foto2'), JobState.pending);
      expect(await rig.stateOf('foto3'), JobState.pending);
      expect(await rig.withState(JobState.inFlight), isEmpty);
    });
  });
}
