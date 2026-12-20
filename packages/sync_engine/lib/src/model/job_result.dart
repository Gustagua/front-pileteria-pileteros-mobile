import 'job.dart';

/// Lo que el transporte le devuelve al motor por cada trabajo, ya clasificado
/// por código (nunca por texto). Son cinco salidas y el motor decide qué hacer
/// con cada una.
sealed class JobResult {
  const JobResult();
}

/// El servidor lo tiene. Pasa a `done`.
final class JobDone extends JobResult {
  const JobDone({this.result, this.alreadyExisted = false});

  /// Lo que devolvió el servidor (por ejemplo, el id del reporte). Queda en
  /// [SyncJob.result] para los trabajos que lo esperaban.
  final Map<String, Object?>? result;

  /// El servidor ya lo tenía («ya estaba»). Es un éxito igual que el otro.
  final bool alreadyExisted;
}

/// Falla pasajera: red caída, tiempo agotado, error 5xx, conflicto pasajero,
/// firma vencida, «la entrada todavía no llegó». Vuelve a `pending`.
final class JobRetry extends JobResult {
  const JobRetry({required this.error, this.networkDown = false, this.after});

  final JobError error;

  /// Fue una falla de red: el motor corta el ciclo entero en vez de seguir con
  /// el próximo trabajo.
  final bool networkDown;

  /// Espera que pidió el servidor, si pidió una. Si es `null`, la decide el
  /// motor.
  final Duration? after;
}

/// El servidor nunca lo va a aceptar así (dato que viola una regla, reporte de
/// otro usuario, plazo vencido, archivo inexistente, permiso denegado con la
/// sesión válida). Pasa a `invalid`, visible, con su motivo.
final class JobInvalid extends JobResult {
  const JobInvalid({required this.error});

  final JobError error;
}

/// HTTP 401: sin token, token inválido o vencido. No es un error del trabajo:
/// vuelve a `pending` sin sumar intentos y la cola queda en «necesita iniciar
/// sesión».
final class JobNeedsSession extends JobResult {
  const JobNeedsSession();
}

/// 429: toda la cola espera lo que indique el servidor. El trabajo vuelve a
/// `pending` sin sumar intentos.
final class JobThrottled extends JobResult {
  const JobThrottled({this.retryAfter});

  /// Lo que pidió el servidor, si lo pidió.
  final Duration? retryAfter;
}
