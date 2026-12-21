import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

void main() {
  group('FakeClock', () {
    test('la hora solo avanza cuando el test lo dice', () {
      final clock = FakeClock(DateTime.utc(2026, 12, 20));

      expect(clock.now(), DateTime.utc(2026, 12, 20));
      clock.advance(const Duration(minutes: 5));
      expect(clock.now(), DateTime.utc(2026, 12, 20, 0, 5));
    });

    test('corre las esperas vencidas, en orden y a su hora', () {
      final clock = FakeClock(DateTime.utc(2026, 12, 20));
      final seen = <String>[];
      clock.schedule(const Duration(seconds: 30), () {
        seen.add('b@${clock.now().second}');
      });
      clock.schedule(const Duration(seconds: 10), () {
        seen.add('a@${clock.now().second}');
      });
      clock.schedule(const Duration(seconds: 90), () => seen.add('c'));

      clock.advance(const Duration(seconds: 60));

      expect(seen, ['a@10', 'b@30']);
      expect(clock.pendingTasks, 1);
      expect(clock.nextTaskAt, DateTime.utc(2026, 12, 20, 0, 1, 30));
    });

    test('al retroceder la hora, las esperas armadas siguen faltando lo '
        'mismo', () {
      final clock = FakeClock(DateTime.utc(2026, 12, 20));
      var ran = false;
      clock.schedule(const Duration(seconds: 15), () => ran = true);

      clock.rewind(const Duration(days: 2));
      clock.advance(const Duration(seconds: 14));
      expect(ran, isFalse);
      clock.advance(const Duration(seconds: 1));

      expect(ran, isTrue);
      expect(clock.now(), DateTime.utc(2026, 12, 18, 0, 0, 15));
    });

    test('una espera cancelada no corre', () {
      final clock = FakeClock();
      var ran = false;
      final task = clock.schedule(const Duration(seconds: 1), () => ran = true);

      task.cancel();
      clock.advance(const Duration(minutes: 1));

      expect(ran, isFalse);
      expect(task.isActive, isFalse);
      expect(clock.pendingTasks, 0);
    });

    test('una espera que programa otra dentro del plazo también corre', () {
      final clock = FakeClock();
      final seen = <int>[];
      clock.schedule(const Duration(seconds: 1), () {
        seen.add(1);
        clock.schedule(const Duration(seconds: 1), () => seen.add(2));
      });

      clock.advance(const Duration(seconds: 5));

      expect(seen, [1, 2]);
    });

    test('una espera que ya corrió deja de estar activa', () {
      final clock = FakeClock();
      final task = clock.schedule(const Duration(seconds: 1), () {});

      expect(task.isActive, isTrue);
      clock.advance(const Duration(seconds: 1));

      expect(task.isActive, isFalse);
    });
  });

  group('SystemClock', () {
    test('da la hora en UTC y corre la espera una vez', () async {
      const clock = SystemClock();
      final completer = Completer<void>();

      expect(clock.now().isUtc, isTrue);
      final task = clock.schedule(
        const Duration(milliseconds: 5),
        completer.complete,
      );
      expect(task.isActive, isTrue);
      await completer.future;

      expect(task.isActive, isFalse);
    });

    test('una espera cancelada no corre', () async {
      const clock = SystemClock();
      var ran = false;
      final task = clock.schedule(
        const Duration(milliseconds: 5),
        () => ran = true,
      );

      task.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(ran, isFalse);
      expect(task.isActive, isFalse);
    });
  });
}
