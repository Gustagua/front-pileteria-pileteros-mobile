/// Puerto abstracto para logging.
///
/// Permite desacoplar la implementación de logging del código de negocio.
abstract interface class LoggerPort {
  /// Log de depuración (solo en desarrollo).
  void debug(String message, {Map<String, dynamic>? ctx});

  /// Log informativo.
  void info(String message, {Map<String, dynamic>? ctx});

  /// Log de advertencia.
  void warn(String message, {Map<String, dynamic>? ctx});

  /// Log de error.
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  });
}

/// Logger nulo que no hace nada (para usar cuando no se provee logger).
class NullLogger implements LoggerPort {
  const NullLogger();

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) {}

  @override
  void info(String message, {Map<String, dynamic>? ctx}) {}

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) {}

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {}
}
