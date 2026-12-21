// La espera entre intentos: crece y se queda en el tope, sin abandonar nunca.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

void main() {
  const backoff = RetryBackoff();

  test('crece: 15 s, 30 s, 1 min, 2 min y 5 min de tope', () {
    expect(
      [for (var n = 1; n <= 5; n++) backoff.delayFor(n)],
      const [
        Duration(seconds: 15),
        Duration(seconds: 30),
        Duration(minutes: 1),
        Duration(minutes: 2),
        Duration(minutes: 5),
      ],
    );
    expect(backoff.max, const Duration(minutes: 5));
  });

  test('pasado el tope se queda en el tope: no hay máximo de intentos', () {
    expect(backoff.delayFor(6), const Duration(minutes: 5));
    expect(backoff.delayFor(1000), const Duration(minutes: 5));
    expect(backoff.delayFor(1 << 30), const Duration(minutes: 5));
  });

  test('un número de intento menor que 1 cuenta como el primero', () {
    expect(backoff.delayFor(0), const Duration(seconds: 15));
    expect(backoff.delayFor(-3), const Duration(seconds: 15));
  });

  test('las esperas se pueden cambiar', () {
    const custom = RetryBackoff(steps: [Duration(seconds: 1)]);
    expect(custom.delayFor(1), const Duration(seconds: 1));
    expect(custom.delayFor(9), const Duration(seconds: 1));
  });
}
