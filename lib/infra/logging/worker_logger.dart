import 'package:flutter/foundation.dart';

import 'logger_port.dart';

/// Logger específico para uso en isolates de Workmanager.
///
/// Este logger es ligero y no tiene dependencias que no funcionen en isolates.
/// Usa print() directamente ya que está en un contexto de background.
class WorkerLogger implements LoggerPort {
  const WorkerLogger({this.tag = 'GPG/Worker'});

  final String tag;

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) {
    if (kDebugMode) {
      _log('DEBUG', message, ctx);
    }
  }

  @override
  void info(String message, {Map<String, dynamic>? ctx}) {
    _log('INFO', message, ctx);
  }

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) {
    _log('WARN', message, ctx);
  }

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {
    final fullCtx = <String, dynamic>{...?ctx};
    if (exception != null) {
      fullCtx['exception'] = exception.toString();
    }

    _log('ERROR', message, fullCtx);

    if (stackTrace != null && kDebugMode) {
      // ignore: avoid_print
      print('[$tag] StackTrace: $stackTrace');
    }
  }

  void _log(String level, String message, Map<String, dynamic>? ctx) {
    final timestamp = DateTime.now().toIso8601String().substring(11, 23);
    final ctxStr = ctx != null && ctx.isNotEmpty ? ' $ctx' : '';

    // En worker siempre usamos print ya que no hay acceso a dart:developer
    // ignore: avoid_print
    print('[$timestamp] [$tag/$level] $message$ctxStr');
  }
}
