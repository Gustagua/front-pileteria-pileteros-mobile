// UUID v7 (RFC 9562 §5.7), portado de Colportores: los ids que genera el
// teléfono son la clave de idempotencia de cada trabajo.

import 'dart:math';

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

final _format = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

void main() {
  test('tiene el formato, la versión 7 y la variante RFC', () {
    final uuid = UuidV7();
    for (var i = 0; i < 200; i++) {
      expect(uuid.next(), matches(_format));
    }
  });

  test('el timestamp va adelante y en big-endian', () {
    final moment = DateTime.utc(2026, 12, 20, 8);
    final generated = UuidV7(clock: () => moment).next();

    final ms = int.parse(
      generated.substring(0, 8) + generated.substring(9, 13),
      radix: 16,
    );
    expect(ms, moment.millisecondsSinceEpoch);
  });

  test('ordena por tiempo: ordenar como texto es ordenar por fecha', () {
    var ms = DateTime.utc(2026, 12, 20).millisecondsSinceEpoch;
    final uuid = UuidV7(
      clock: () => DateTime.fromMillisecondsSinceEpoch(ms += 1, isUtc: true),
    );

    final generated = [for (var i = 0; i < 100; i++) uuid.next()];
    expect(generated, orderedEquals([...generated]..sort()));
  });

  test('dentro del mismo milisegundo también ordena', () {
    // El reloj no avanza: solo el contador de rand_a los separa.
    final fixed = DateTime.utc(2026, 12, 20);
    final uuid = UuidV7(clock: () => fixed);

    final generated = [for (var i = 0; i < 500; i++) uuid.next()];
    expect(generated, orderedEquals([...generated]..sort()));
    expect(generated.toSet(), hasLength(500));
  });

  test('no se repite ni con un generador pobre', () {
    // Random(1) es determinista: si la unicidad dependiera solo del azar, esto
    // colisionaría.
    final uuid = UuidV7(random: Random(1), clock: () => DateTime.utc(2026));
    final generated = {for (var i = 0; i < 5000; i++) uuid.next()};
    expect(generated, hasLength(5000));
  });
}
