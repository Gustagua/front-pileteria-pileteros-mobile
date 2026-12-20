// UUID v7, en Dart puro (portado de Colportores).
//
// v7 y no v4 porque los ids que genera el teléfono (la clave de idempotencia
// de un trabajo) tienen que ser **ordenables por tiempo**: así los ids de
// trabajos hechos el mismo día quedan juntos y en orden al listarlos o
// guardarlos. Son treinta líneas: evita una dependencia más en el núcleo.

import 'dart:math';

/// Generador de UUID v7 (RFC 9562 §5.7): 48 bits de milisegundos Unix, versión
/// 7, 12 bits de contador y 62 bits al azar.
class UuidV7 {
  UuidV7({Random? random, DateTime Function()? clock})
    : _random = random ?? Random.secure(),
      _clock = clock ?? DateTime.now;

  final Random _random;
  final DateTime Function() _clock;

  int _lastMs = 0;
  int _counter = 0;

  String next() {
    final ms = _clock().millisecondsSinceEpoch;

    // Dos ids en el mismo milisegundo tienen que seguir saliendo en orden: el
    // contador ocupa rand_a, el campo que RFC 9562 reserva para esto.
    if (ms == _lastMs) {
      _counter++;
    } else {
      _lastMs = ms;
      _counter = _random.nextInt(1 << 10);
    }
    final randA = _counter & 0xfff;

    final b = List<int>.filled(16, 0);
    for (var i = 0; i < 6; i++) {
      b[i] = (ms >> (40 - i * 8)) & 0xff; // unix_ts_ms, big-endian
    }
    b[6] = 0x70 | (randA >> 8); // versión 7
    b[7] = randA & 0xff;
    for (var i = 8; i < 16; i++) {
      b[i] = _random.nextInt(256);
    }
    b[8] = (b[8] & 0x3f) | 0x80; // variante RFC 4122

    final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
