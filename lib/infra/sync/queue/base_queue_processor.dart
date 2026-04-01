// lib/infra/sync/queue/base_queue_processor.dart
//
// Implementación base de QueueProcessor.
// Maneja la lógica común de Hive, retry, backoff, etc.
// Subclases solo implementan la lógica específica de su dominio.

import 'package:hive/hive.dart';

import '../../logging/logger_port.dart';
import 'process_result.dart';
import 'queue_processor.dart';
import 'queue_retry_policy.dart';
import 'queue_status.dart';

/// Item base de cola.
///
/// Las subclases deben extender este mixin para tener
/// los campos mínimos requeridos por [BaseQueueProcessor].
mixin QueueItemMixin {
  /// ID único del item (generado localmente).
  String get clientLocalId;

  /// Estado actual del item.
  QueueStatus get status;

  /// Número de intentos realizados.
  int get attemptCount;

  /// Cuándo reintentar (si status == retrying).
  DateTime? get nextRetryAt;

  /// Último error (si hubo).
  String? get lastError;

  /// Fecha de creación.
  DateTime get createdAt;

  /// Crea una copia con los campos actualizados.
  QueueItemMixin copyWithStatus({
    required QueueStatus status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
  });
}

/// Implementación base de [QueueProcessor].
///
/// Maneja:
/// - Registro de adapters Hive
/// - Apertura/cierre de boxes
/// - Lógica de retry con backoff exponencial
/// - Clasificación de errores (transitorios vs permanentes)
/// - Estadísticas de procesamiento
///
/// Las subclases implementan:
/// - [getPendingItems]: Filtrado de items pendientes
/// - [processItem]: Lógica específica de procesamiento
/// - [updateItemStatus]: Actualización de estado en Hive
/// - [markCompleted]: Limpieza post-éxito (opcional)
abstract class BaseQueueProcessor<T extends HiveObject>
    implements QueueProcessor {
  BaseQueueProcessor({
    required this.id,
    required this.priority,
    required this.boxName,
    required this.hiveTypeId,
    required LoggerPort logger,
    QueueRetryPolicy? retryPolicy,
  })  : _logger = logger,
        _retryPolicy = retryPolicy ?? QueueRetryPolicy.standard;

  @override
  final String id;

  @override
  final int priority;

  @override
  final String boxName;

  @override
  final int hiveTypeId;

  /// Política de reintentos (configurable por processor).
  final QueueRetryPolicy _retryPolicy;

  final LoggerPort _logger;

  Box<T>? _box;

  /// Box Hive (disponible después de [initialize]).
  Box<T>? get box => _box;

  /// Obtiene items pendientes del box.
  ///
  /// Debe filtrar items con status `pending` o `retrying` (si nextRetryAt pasó).
  /// El orden debe ser FIFO (por createdAt).
  List<T> getPendingItems(Box<T> box);

  /// Procesa un item específico.
  ///
  /// Implementar la lógica de negocio aquí (llamadas a API, etc.).
  /// Usar [handleTransientError] para errores que deben reintentarse.
  Future<ProcessResult> processItem(T item);

  /// Actualiza el estado de un item en Hive.
  Future<void> updateItemStatus(
    T item,
    QueueStatus status, {
    String? error,
    int? attemptCount,
    DateTime? nextRetryAt,
  });

  /// Marca un item como completado y opcionalmente lo elimina.
  ///
  /// Por defecto elimina el item de la box.
  Future<void> markCompleted(T item) async {
    if (_box != null) {
      final key = item is QueueItemMixin
          ? (item as QueueItemMixin).clientLocalId
          : item.key;
      await _box!.delete(key);
    }
  }

  @override
  Future<void> initialize() async {
    if (_box != null && _box!.isOpen) return;

    // Los adapters se registran globalmente en HiveConfig._registerAdapters()
    // No es necesario registrarlos aquí.

    _box = await Hive.openBox<T>(boxName);
    _logger.debug('$id processor initialized', ctx: {'box': boxName});
  }

  @override
  Future<bool> hasPending() async {
    if (_box == null || !_box!.isOpen) return false;
    return getPendingItems(_box!).isNotEmpty;
  }

  @override
  Future<Map<QueueStatus, int>> countByStatus() async {
    final counts = <QueueStatus, int>{
      for (final status in QueueStatus.values) status: 0,
    };

    if (_box == null || !_box!.isOpen) return counts;

    for (final item in _box!.values) {
      if (item is QueueItemMixin) {
        final status = (item as QueueItemMixin).status;
        counts[status] = (counts[status] ?? 0) + 1;
      }
    }

    return counts;
  }

  @override
  Future<ProcessResult> processNext() async {
    if (_box == null || !_box!.isOpen) return const ProcessEmpty();

    final pending = getPendingItems(_box!);
    if (pending.isEmpty) return const ProcessEmpty();

    final item = pending.first;

    _logger.debug('Processing item', ctx: {
      'processor': id,
      'item_id': item is QueueItemMixin ? (item as QueueItemMixin).clientLocalId : 'unknown',
    });

    try {
      return await processItem(item);
    } catch (e, st) {
      _logger.error('Unexpected error processing item',
          exception: e, stackTrace: st, ctx: {'processor': id});
      return await handleTransientError(item, e.toString());
    }
  }

  @override
  Future<ProcessSummary> processAll() async {
    final stopwatch = Stopwatch()..start();
    var successCount = 0;
    var retryCount = 0;
    var failureCount = 0;
    final errors = <String>[];

    while (true) {
      final result = await processNext();

      switch (result) {
        case ProcessSuccess():
          successCount++;
        case ProcessRetry(:final reason):
          retryCount++;
          _logger.debug('Item queued for retry', ctx: {
            'processor': id,
            'reason': reason,
          });
        case ProcessFailure(:final reason):
          failureCount++;
          errors.add(reason);
          _logger.warn('Item failed permanently', ctx: {
            'processor': id,
            'reason': reason,
          });
        case ProcessEmpty():
          // No más pendientes
          break;
      }

      if (result is ProcessEmpty) break;
    }

    stopwatch.stop();

    final summary = ProcessSummary(
      processorId: id,
      totalProcessed: successCount + retryCount + failureCount,
      successCount: successCount,
      retryCount: retryCount,
      failureCount: failureCount,
      duration: stopwatch.elapsed,
      errors: errors,
    );

    // Solo loguear si hubo items procesados
    if (summary.totalProcessed > 0) {
      _logger.info('Finished processAll', ctx: {
        'processor': id,
        'summary': summary.toString(),
      });
    }

    return summary;
  }

  @override
  Future<int> cleanupCompleted() async {
    if (_box == null || !_box!.isOpen) return 0;

    var count = 0;
    final keysToDelete = <dynamic>[];

    for (final key in _box!.keys) {
      final item = _box!.get(key);
      if (item is QueueItemMixin &&
          (item as QueueItemMixin).status == QueueStatus.completed) {
        keysToDelete.add(key);
      }
    }

    for (final key in keysToDelete) {
      await _box!.delete(key);
      count++;
    }

    if (count > 0) {
      _logger.debug('Cleaned up completed items', ctx: {
        'processor': id,
        'count': count,
      });
    }

    return count;
  }

  @override
  Future<void> dispose() async {
    if (_box != null && _box!.isOpen) {
      await _box!.close();
    }
    _box = null;
    _logger.debug('$id processor disposed');
  }

  // ════════════════════════════════════════════════════════════════════════════
  // HELPERS PARA SUBCLASES
  // ════════════════════════════════════════════════════════════════════════════

  /// Calcula backoff exponencial usando la política configurada.
  Duration calculateBackoff(int attemptCount) {
    return _retryPolicy.calculateDelayWithJitter(attemptCount);
  }

  /// Maneja una excepción usando la política de retry unificada.
  ///
  /// Este es el método principal que deben usar las subclases.
  /// Clasifica el error y actualiza el estado del item apropiadamente.
  Future<ProcessResult> handleException(T item, Object exception) async {
    if (item is! QueueItemMixin) {
      _logger.warn('Item does not implement QueueItemMixin', ctx: {
        'processor': id,
      });
      return ProcessFailure(reason: exception.toString());
    }

    final mixin = item as QueueItemMixin;
    final decision = _retryPolicy.decideFromException(
      exception,
      mixin.attemptCount,
    );

    _logger.debug('Retry decision', ctx: {
      'processor': id,
      'decision': decision.runtimeType.toString(),
      'attemptCount': mixin.attemptCount,
    });

    switch (decision) {
      case QueueRetryAfter(:final delay, :final reason):
        final newAttemptCount = mixin.attemptCount + 1;
        final nextRetry = DateTime.now().add(delay);

        await updateItemStatus(
          item,
          QueueStatus.retrying,
          error: reason,
          attemptCount: newAttemptCount,
          nextRetryAt: nextRetry,
        );

        return ProcessRetry(
          reason: reason,
          nextRetryAt: nextRetry,
          attemptCount: newAttemptCount,
        );

      case QueueAbort(:final reason):
        await updateItemStatus(
          item,
          QueueStatus.failed,
          error: reason,
          attemptCount: mixin.attemptCount + 1,
        );
        return ProcessFailure(reason: reason, shouldNotify: true);

      case QueueTreatAsSuccess(:final existingId):
        await markCompleted(item);
        return ProcessSuccess(alreadyExisted: true, remoteId: existingId);

      case QueueRefreshSession(:final reason):
        // Las subclases pueden sobrescribir este comportamiento
        // Por defecto, tratamos como retry
        await updateItemStatus(
          item,
          QueueStatus.retrying,
          error: 'Session refresh needed: $reason',
          attemptCount: mixin.attemptCount,
          nextRetryAt: DateTime.now().add(const Duration(seconds: 5)),
        );
        return ProcessRetry(
          reason: reason,
          nextRetryAt: DateTime.now().add(const Duration(seconds: 5)),
          attemptCount: mixin.attemptCount,
        );
    }
  }

  /// @deprecated Usar [handleException] en su lugar.
  /// Maneja un error transitorio (red, timeout, etc.).
  Future<ProcessResult> handleTransientError(T item, String reason) async {
    if (item is! QueueItemMixin) {
      _logger.warn('Item does not implement QueueItemMixin', ctx: {
        'processor': id,
      });
      return ProcessFailure(reason: reason);
    }

    final mixin = item as QueueItemMixin;
    final newAttemptCount = mixin.attemptCount + 1;

    if (_retryPolicy.maxRetries >= 0 &&
        newAttemptCount >= _retryPolicy.maxRetries) {
      await updateItemStatus(
        item,
        QueueStatus.failed,
        error: 'Max retries exceeded: $reason',
        attemptCount: newAttemptCount,
      );
      return ProcessFailure(
          reason: 'Max retries (${_retryPolicy.maxRetries}) exceeded: $reason');
    }

    final backoff = calculateBackoff(newAttemptCount);
    final nextRetry = DateTime.now().add(backoff);

    await updateItemStatus(
      item,
      QueueStatus.retrying,
      error: reason,
      attemptCount: newAttemptCount,
      nextRetryAt: nextRetry,
    );

    return ProcessRetry(
      reason: reason,
      nextRetryAt: nextRetry,
      attemptCount: newAttemptCount,
    );
  }

  /// @deprecated Usar [handleException] en su lugar.
  /// Maneja un error permanente (datos inválidos, etc.).
  Future<ProcessResult> handlePermanentError(T item, String reason) async {
    if (item is QueueItemMixin) {
      await updateItemStatus(
        item,
        QueueStatus.failed,
        error: reason,
        attemptCount: (item as QueueItemMixin).attemptCount + 1,
      );
    }
    return ProcessFailure(reason: reason, shouldNotify: true);
  }
}
