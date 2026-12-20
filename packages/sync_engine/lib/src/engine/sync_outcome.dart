import '../model/job_result.dart';
import '../ports/trigger_port.dart';

/// Cómo terminó un ciclo.
final class SyncOutcome {
  const SyncOutcome({
    required this.reason,
    this.sent = 0,
    this.invalidated = 0,
    this.skipped = false,
    this.throttledUntil,
    this.failure,
  });

  /// Por qué arrancó el ciclo.
  final SyncTriggerReason reason;

  /// Trabajos que el servidor confirmó en este ciclo (incluye los «ya estaba»).
  final int sent;

  /// Trabajos que el servidor rechazó para siempre y pasaron a `invalid`.
  final int invalidated;

  /// El ciclo no llegó a correr: ya había uno en curso o el motor está apagado.
  final bool skipped;

  /// Hasta cuándo toda la subida está frenada por un 429. Es solo memoria: si
  /// se cierra la app, la espera se pierde.
  final DateTime? throttledUntil;

  /// La salida que cortó el ciclo: [JobRetry] (los trabajos volvieron a
  /// `pending`), [JobNeedsSession] (sin sesión o 401) o [JobThrottled] (429).
  /// `null` si el ciclo llegó hasta el final.
  final JobResult? failure;

  bool get ok => !skipped && failure == null;
}
