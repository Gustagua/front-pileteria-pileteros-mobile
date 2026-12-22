import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;

import '../crash_reporting/crash_reporter.dart';

/// Decorador de [LoggerPort] que manda a [CrashReporter] cada `error(...)`
/// (G-19). Todo el resto de los niveles solo se delega.
///
/// Es defensivo: un fallo del reporter no se propaga ni cambia lo que hace el
/// logger de adentro. El contexto de cada log se limpia de datos personales
/// antes de salir (lo hace `SentryCrashReporter`, con `CrashScrubber`).
class CrashReportingLogger implements LoggerPort {
  CrashReportingLogger({
    required LoggerPort inner,
    required CrashReporter reporter,
  }) : _inner = inner,
       _reporter = reporter;

  final LoggerPort _inner;
  final CrashReporter _reporter;

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) =>
      _inner.debug(message, ctx: ctx);

  @override
  void info(String message, {Map<String, dynamic>? ctx}) =>
      _inner.info(message, ctx: ctx);

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      _inner.warn(message, ctx: ctx);

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {
    _inner.error(
      message,
      exception: exception,
      stackTrace: stackTrace,
      ctx: ctx,
    );
    if (!_reporter.isEnabled) return;
    try {
      _reporter.captureError(
        message,
        exception: exception,
        stackTrace: stackTrace,
        ctx: ctx,
      );
    } catch (_) {
      // Nunca dejar que el reporte rompa el flujo que estaba logueando.
    }
  }
}
