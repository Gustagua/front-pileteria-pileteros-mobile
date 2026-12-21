/// La espera entre un intento fallido de un trabajo y el siguiente.
///
/// Crece con cada intento (15 s, 30 s, 1 min, 2 min) y se queda en el tope
/// (5 min): una cola con la red mala no martilla al servidor, y un trabajo
/// que falló mil veces sigue intentándose cada 5 minutos. **No hay máximo de
/// intentos**: la espera nunca se convierte en abandono.
final class RetryBackoff {
  const RetryBackoff({
    this.steps = const [
      Duration(seconds: 15),
      Duration(seconds: 30),
      Duration(minutes: 1),
      Duration(minutes: 2),
      Duration(minutes: 5),
    ],
  });

  /// Las esperas, de la primera falla en adelante. La última es el tope. No
  /// puede estar vacía.
  final List<Duration> steps;

  /// El tope: lo más que espera un trabajo entre dos intentos.
  Duration get max => steps.last;

  /// La espera tras el intento fallido número [attempt] (1 es el primero).
  /// Un número menor que 1 se trata como el primero.
  Duration delayFor(int attempt) {
    final index = attempt < 1 ? 0 : attempt - 1;
    return index >= steps.length ? steps.last : steps[index];
  }
}
