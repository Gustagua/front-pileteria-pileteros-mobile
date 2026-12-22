import 'dart:convert';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;
import 'package:hive_ce/hive.dart';

import 'models/log_entry.dart';

/// Nombre de la box (sin cifrar) donde el worker y el main isolate
/// persisten sus logs estructurados. Compartida entre ambos isolates.
const String kWorkerLogsBoxName = 'worker_logs_box';

/// Decorador de [LoggerPort] que ademas de delegar al inner, persiste cada
/// entrada en una box Hive (`worker_logs_box`). Permite ver los logs del
/// worker isolate desde la UI del main isolate y exportarlos remotamente.
///
/// Es defensivo: si la box no esta abierta o falla la escritura, no
/// propaga la excepcion (un crash del logger matar el worker entero).
class PersistentLogger implements LoggerPort {
  PersistentLogger({
    required LoggerPort inner,
    required Box<LogEntry> box,
    required this.source,
    required this.runId,
    this.tag = 'GPG',
    this.maxEntries = 500,
  })  : _inner = inner,
        _box = box;

  final LoggerPort _inner;
  final Box<LogEntry> _box;

  /// `'main'` o `'worker'`.
  final String source;

  /// UUID corto para agrupar logs de una corrida del worker.
  final String runId;

  /// Tag por defecto si la entrada no define uno.
  final String tag;

  /// Maximo de entries en la box antes de purgar las mas viejas.
  final int maxEntries;

  static final Set<String> _redactedKeys = {'token', 'password', 'secret', 'authorization'};

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) {
    _inner.debug(message, ctx: ctx);
    _persist('DEBUG', message, ctx);
  }

  @override
  void info(String message, {Map<String, dynamic>? ctx}) {
    _inner.info(message, ctx: ctx);
    _persist('INFO', message, ctx);
  }

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) {
    _inner.warn(message, ctx: ctx);
    _persist('WARN', message, ctx);
  }

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {
    _inner.error(message, exception: exception, stackTrace: stackTrace, ctx: ctx);
    final fullCtx = <String, dynamic>{...?ctx};
    if (exception != null) fullCtx['exception'] = exception.toString();
    if (stackTrace != null) fullCtx['stack_trace'] = stackTrace.toString();
    _persist('ERROR', message, fullCtx);
  }

  void _persist(String level, String message, Map<String, dynamic>? ctx) {
    try {
      if (!_box.isOpen) return;

      final entry = LogEntry(
        timestamp: DateTime.now(),
        level: level,
        tag: tag,
        message: message,
        contextJson: _encodeContext(ctx),
        source: source,
        runId: runId,
      );
      _box.add(entry);
      _rotateIfNeeded();
    } catch (_) {
      // swallow: nunca dejar que el logger crashee el worker
    }
  }

  String? _encodeContext(Map<String, dynamic>? ctx) {
    if (ctx == null || ctx.isEmpty) return null;
    try {
      return jsonEncode(_sanitize(ctx));
    } catch (_) {
      return ctx.toString();
    }
  }

  Map<String, dynamic> _sanitize(Map<String, dynamic> ctx) {
    final out = <String, dynamic>{};
    ctx.forEach((key, value) {
      final lower = key.toLowerCase();
      final isSensitive = _redactedKeys.any(lower.contains);
      if (isSensitive) {
        out[key] = '<redacted>';
      } else if (value is Map<String, dynamic>) {
        out[key] = _sanitize(value);
      } else {
        out[key] = value;
      }
    });
    return out;
  }

  void _rotateIfNeeded() {
    final overflow = _box.length - maxEntries;
    if (overflow <= 0) return;
    final keysToDelete = _box.keys.take(overflow).toList();
    _box.deleteAll(keysToDelete);
  }
}
