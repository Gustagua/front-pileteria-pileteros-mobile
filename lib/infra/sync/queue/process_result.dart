// lib/infra/sync/queue/process_result.dart
//
// Resultados de procesamiento de items de cola.

/// Resultado de procesar un item de cola.
sealed class ProcessResult {
  const ProcessResult();
}

/// Procesado exitosamente.
class ProcessSuccess extends ProcessResult {
  const ProcessSuccess({
    this.remoteId,
    this.alreadyExisted = false,
  });

  /// ID remoto asignado (si aplica).
  final String? remoteId;

  /// True si el item ya existía en el servidor (idempotencia).
  final bool alreadyExisted;

  @override
  String toString() => 'ProcessSuccess(remoteId: $remoteId, alreadyExisted: $alreadyExisted)';
}

/// Retry programado para más tarde.
class ProcessRetry extends ProcessResult {
  const ProcessRetry({
    required this.reason,
    required this.nextRetryAt,
    required this.attemptCount,
  });

  /// Razón del retry.
  final String reason;

  /// Cuándo reintentar.
  final DateTime nextRetryAt;

  /// Número de intento actual.
  final int attemptCount;

  @override
  String toString() =>
      'ProcessRetry(reason: $reason, attemptCount: $attemptCount, nextRetryAt: $nextRetryAt)';
}

/// Fallo permanente (no reintentar).
class ProcessFailure extends ProcessResult {
  const ProcessFailure({
    required this.reason,
    this.shouldNotify = false,
  });

  /// Razón del fallo.
  final String reason;

  /// Si se debe notificar al usuario.
  final bool shouldNotify;

  @override
  String toString() => 'ProcessFailure(reason: $reason, shouldNotify: $shouldNotify)';
}

/// No había items pendientes.
class ProcessEmpty extends ProcessResult {
  const ProcessEmpty();

  @override
  String toString() => 'ProcessEmpty()';
}

/// Resumen de procesamiento de una cola completa.
class ProcessSummary {
  const ProcessSummary({
    required this.processorId,
    required this.totalProcessed,
    required this.successCount,
    required this.retryCount,
    required this.failureCount,
    required this.duration,
    this.errors = const [],
  });

  /// ID del processor que generó este resumen.
  final String processorId;

  /// Total de items procesados.
  final int totalProcessed;

  /// Items exitosos.
  final int successCount;

  /// Items que serán reintentados.
  final int retryCount;

  /// Items con fallo permanente.
  final int failureCount;

  /// Duración del procesamiento.
  final Duration duration;

  /// Lista de mensajes de error (para logging/debugging).
  final List<String> errors;

  /// True si hubo fallos permanentes.
  bool get hasFailures => failureCount > 0;

  /// True si todo fue exitoso.
  bool get allSuccessful => failureCount == 0 && retryCount == 0;

  @override
  String toString() => 'ProcessSummary('
      'processor: $processorId, '
      'total: $totalProcessed, '
      'success: $successCount, '
      'retry: $retryCount, '
      'failed: $failureCount, '
      'duration: ${duration.inMilliseconds}ms)';
}
