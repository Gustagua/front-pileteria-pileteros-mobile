// lib/infra/sync/queue_worker/worker_state.dart
//
// Estados y resultados del worker de upload.

/// Estados del worker.
enum WorkerState {
  /// En espera, cola vacía
  sleeping,

  /// Esperando conexión a internet
  waitingForConnection,

  /// Procesando items
  uploading,

  /// Detenido
  stopped,
}

/// Resultado de un intento de upload.
sealed class UploadAttemptResult {
  const UploadAttemptResult();
}

/// Upload exitoso.
class UploadSuccess extends UploadAttemptResult {
  const UploadSuccess({
    required this.remoteId,
    this.alreadyExists = false,
  });

  final int remoteId;
  final bool alreadyExists;
}

/// Reintentar más tarde (error transitorio).
class UploadRetryLater extends UploadAttemptResult {
  const UploadRetryLater({
    required this.reason,
    required this.delay,
  });

  final String reason;
  final Duration delay;
}

/// Fallo permanente (no reintentar).
class UploadPermanentFailure extends UploadAttemptResult {
  const UploadPermanentFailure({required this.reason});

  final String reason;
}

/// Estadísticas de un ciclo de procesamiento.
class ProcessingStats {
  const ProcessingStats({
    required this.total,
    required this.success,
    required this.failed,
    required this.retrying,
  });

  final int total;
  final int success;
  final int failed;
  final int retrying;

  bool get allSuccess => failed == 0 && retrying == 0;
  bool get hasErrors => failed > 0;
}
