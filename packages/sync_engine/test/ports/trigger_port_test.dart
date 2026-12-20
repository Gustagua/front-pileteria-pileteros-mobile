import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

void main() {
  late InMemorySyncTriggers triggers;

  setUp(() => triggers = InMemorySyncTriggers());
  tearDown(() => triggers.dispose());

  group('contrato de los disparadores', () {
    test('cada disparo llega al oyente, en orden', () async {
      final seen = <SyncTriggerReason>[];
      final sub = triggers.triggers.listen(seen.add);

      triggers
        ..fire(SyncTriggerReason.appStarted)
        ..fire(SyncTriggerReason.networkRestored)
        ..fire(SyncTriggerReason.jobEnqueued);
      await pumpEventQueue();

      expect(seen, [
        SyncTriggerReason.appStarted,
        SyncTriggerReason.networkRestored,
        SyncTriggerReason.jobEnqueued,
      ]);
      await sub.cancel();
    });

    test('cubre abrir, volver, red y encolar', () {
      expect(
        SyncTriggerReason.values,
        containsAll([
          SyncTriggerReason.appStarted,
          SyncTriggerReason.appResumed,
          SyncTriggerReason.networkRestored,
          SyncTriggerReason.jobEnqueued,
        ]),
      );
    });

    test('disparar sin oyentes no falla ni se reproduce después', () async {
      triggers.fire(SyncTriggerReason.appResumed);

      final seen = <SyncTriggerReason>[];
      final sub = triggers.triggers.listen(seen.add);
      await pumpEventQueue();

      expect(seen, isEmpty);
      expect(triggers.fired, [SyncTriggerReason.appResumed]);
      await sub.cancel();
    });

    test('todos los oyentes reciben todos los disparos', () async {
      final a = <SyncTriggerReason>[];
      final b = <SyncTriggerReason>[];
      final subA = triggers.triggers.listen(a.add);
      final subB = triggers.triggers.listen(b.add);

      triggers
        ..fire(SyncTriggerReason.manual)
        ..fire(SyncTriggerReason.sessionChanged);
      await pumpEventQueue();

      expect(a, [SyncTriggerReason.manual, SyncTriggerReason.sessionChanged]);
      expect(b, a);
      await subA.cancel();
      await subB.cancel();
    });

    test('un oyente que se va deja de recibir', () async {
      final seen = <SyncTriggerReason>[];
      final sub = triggers.triggers.listen(seen.add);

      triggers.fire(SyncTriggerReason.manual);
      await pumpEventQueue();
      await sub.cancel();
      triggers.fire(SyncTriggerReason.manual);
      await pumpEventQueue();

      expect(seen, [SyncTriggerReason.manual]);
    });

    test('el puerto no agrupa: dos disparos seguidos llegan los dos', () async {
      final seen = <SyncTriggerReason>[];
      final sub = triggers.triggers.listen(seen.add);

      triggers
        ..fire(SyncTriggerReason.jobEnqueued)
        ..fire(SyncTriggerReason.jobEnqueued);
      await pumpEventQueue();

      expect(seen, hasLength(2));
      await sub.cancel();
    });

    test('después de dispose se ignora lo disparado', () async {
      final seen = <SyncTriggerReason>[];
      triggers.triggers.listen(seen.add);

      triggers.dispose();
      triggers.fire(SyncTriggerReason.manual);
      await pumpEventQueue();

      expect(seen, isEmpty);
      expect(triggers.fired, isEmpty);
    });
  });
}
