import 'dart:developer' as dev;
import 'package:flutter/foundation.dart';

import 'logger_port.dart';

/// Implementación de logger para consola.
class ConsoleLogger implements LoggerPort {
  ConsoleLogger({this.tag = 'GPG'});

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

    if (exception != null || stackTrace != null) {
      dev.log(
        message,
        name: tag,
        error: exception,
        stackTrace: stackTrace,
      );
    }
  }

  void _log(String level, String message, Map<String, dynamic>? ctx) {
    final timestamp = DateTime.now().toIso8601String().substring(11, 23);
    final ctxStr = ctx != null && ctx.isNotEmpty ? ' $ctx' : '';

    if (kDebugMode) {
      // ignore: avoid_print
      print('[$timestamp] [$tag/$level] $message$ctxStr');
    } else {
      dev.log('$message$ctxStr', name: '$tag/$level');
    }
  }
}
