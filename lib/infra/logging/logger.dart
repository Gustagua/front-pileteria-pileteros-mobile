/// Abstracción de logging para la aplicación.
///
/// Permite cambiar la implementación (print, crashlytics, etc.)
/// sin modificar el código de dominio.
abstract interface class LoggerPort {
  /// Log de debug (solo desarrollo).
  void debug(String message, {Map<String, Object>? ctx});

  /// Log informativo.
  void info(String message, {Map<String, Object>? ctx});

  /// Log de advertencia.
  void warn(String message, {Map<String, Object>? ctx, Object? error});

  /// Log de error.
  void error(
    String message, {
    Map<String, Object>? ctx,
    Object? error,
    StackTrace? stackTrace,
  });
}

/// Implementación básica de logger para desarrollo (usa print).
class DevelopmentLogger implements LoggerPort {
  const DevelopmentLogger({this.minLevel = LogLevel.debug});

  final LogLevel minLevel;

  @override
  void debug(String message, {Map<String, Object>? ctx}) {
    if (minLevel.index <= LogLevel.debug.index) {
      _log('DEBUG', message, ctx);
    }
  }

  @override
  void info(String message, {Map<String, Object>? ctx}) {
    if (minLevel.index <= LogLevel.info.index) {
      _log('INFO', message, ctx);
    }
  }

  @override
  void warn(String message, {Map<String, Object>? ctx, Object? error}) {
    if (minLevel.index <= LogLevel.warn.index) {
      _log('WARN', message, ctx, error: error);
    }
  }

  @override
  void error(
    String message, {
    Map<String, Object>? ctx,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (minLevel.index <= LogLevel.error.index) {
      _log('ERROR', message, ctx, error: error, stackTrace: stackTrace);
    }
  }

  void _log(
    String level,
    String message,
    Map<String, Object>? ctx, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final timestamp = DateTime.now().toIso8601String();
    final buffer = StringBuffer()
      ..write('[$timestamp] $level: $message');

    if (ctx != null && ctx.isNotEmpty) {
      buffer.write(' | ctx: $ctx');
    }

    if (error != null) {
      buffer.write(' | error: $error');
    }

    // ignore: avoid_print
    print(buffer.toString());

    if (stackTrace != null) {
      // ignore: avoid_print
      print(stackTrace);
    }
  }
}

/// Niveles de log.
enum LogLevel { debug, info, warn, error }

/// Logger nulo para tests.
class NoOpLogger implements LoggerPort {
  const NoOpLogger();

  @override
  void debug(String message, {Map<String, Object>? ctx}) {}

  @override
  void info(String message, {Map<String, Object>? ctx}) {}

  @override
  void warn(String message, {Map<String, Object>? ctx, Object? error}) {}

  @override
  void error(
    String message, {
    Map<String, Object>? ctx,
    Object? error,
    StackTrace? stackTrace,
  }) {}
}
