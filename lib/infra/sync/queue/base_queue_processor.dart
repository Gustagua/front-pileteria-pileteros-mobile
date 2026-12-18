// lib/infra/sync/queue/base_queue_processor.dart
//
// Implementación base de QueueProcessor.
// Maneja la lógica común de Hive, retry, backoff, etc.
// Subclases solo implementan la lógica específica de su dominio.

import 'package:hive/hive.dart';

import '../../logging/logger_port.dart';
import '../../storage/worker_supabase_client.dart';
import 'process_result.dart';
import 'queue_processor.dart';
import 'queue_retry_policy.dart';
import 'queue_status.dart';

/// Máximo de intentos de refresh de sesión antes de marcar como failed.
const _maxSessionRefreshAttempts = 3;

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

  /// Cuándo pasó el item a `processing` (null si nunca, o si es un item
  /// guardado por una versión anterior que no lo registraba).
  ///
  /// Sirve para detectar trabajos que quedaron «en vuelo» porque el proceso
  /// murió a mitad de camino.
  DateTime? get processingStartedAt;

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
  /// Un item en `processing` por más tiempo que esto se considera trabado
  /// (el proceso murió antes de terminarlo) y vuelve a `pending`.
  static const stuckProcessingThreshold = Duration(minutes: 10);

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
    await recoverStuckItems();
    _logger.debug('$id processor initialized', ctx: {'box': boxName});
  }

  /// Devuelve a `pending` los items que quedaron en `processing` por más de
  /// [stuckProcessingThreshold] (o sin marca de inicio: los dejó una versión
  /// anterior que no la guardaba). Retorna cuántos rescató.
  ///
  /// Es seguro reprocesarlos: cada procesador es idempotente en el servidor
  /// (clave `clientLocalId` o restricción única). El contador de intentos no
  /// se toca.
  Future<int> recoverStuckItems() async {
    final box = _box;
    if (box == null || !box.isOpen) return 0;

    final now = DateTime.now();
    final stuck = <T>[];
    for (final key in box.keys) {
      final item = box.get(key);
      if (item is! QueueItemMixin) continue;
      final mixin = item as QueueItemMixin;
      if (mixin.status != QueueStatus.processing) continue;
      final startedAt = mixin.processingStartedAt;
      if (startedAt == null ||
          now.difference(startedAt) > stuckProcessingThreshold) {
        stuck.add(item as T);
      }
    }

    for (final item in stuck) {
      await updateItemStatus(item, QueueStatus.pending);
    }

    if (stuck.isNotEmpty) {
      _logger.warn('Recovered stuck processing items', ctx: {
        'processor': id,
        'count': stuck.length,
      });
    }
    return stuck.length;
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
        // Contar intentos previos de refresh para este item
        final refreshAttempts = mixin.attemptCount;

        if (refreshAttempts >= _maxSessionRefreshAttempts) {
          _logger.warn('Max session refresh attempts reached', ctx: {
            'processor': id,
            'attempts': refreshAttempts,
          });
          await updateItemStatus(
            item,
            QueueStatus.failed,
            error: 'Auth session irrecuperable después de '
                '$_maxSessionRefreshAttempts intentos: $reason',
            attemptCount: refreshAttempts,
          );
          return ProcessFailure(
            reason: 'Auth session irrecuperable: $reason',
            shouldNotify: true,
          );
        }

        // Intentar refresh real de la sesión
        final refreshed = await WorkerSupabaseClient.refreshSession();
        if (refreshed) {
          _logger.info('Session refreshed, retrying immediately', ctx: {
            'processor': id,
          });
          await updateItemStatus(
            item,
            QueueStatus.retrying,
            error: 'Session refreshed, retrying',
            attemptCount: mixin.attemptCount + 1,
            nextRetryAt: DateTime.now().add(const Duration(seconds: 2)),
          );
          return ProcessRetry(
            reason: 'Session refreshed: $reason',
            nextRetryAt: DateTime.now().add(const Duration(seconds: 2)),
            attemptCount: mixin.attemptCount + 1,
          );
        }

        // Refresh falló - backoff exponencial (30s, 60s, 120s)
        final backoffSeconds = 30 * (1 << mixin.attemptCount);
        final delay = Duration(
          seconds: backoffSeconds.clamp(30, 120),
        );
        _logger.warn('Session refresh failed, backing off', ctx: {
          'processor': id,
          'backoffSeconds': delay.inSeconds,
          'attempt': mixin.attemptCount + 1,
        });
        await updateItemStatus(
          item,
          QueueStatus.retrying,
          error: 'Session refresh failed: $reason',
          attemptCount: mixin.attemptCount + 1,
          nextRetryAt: DateTime.now().add(delay),
        );
        return ProcessRetry(
          reason: 'Session refresh failed: $reason',
          nextRetryAt: DateTime.now().add(delay),
          attemptCount: mixin.attemptCount + 1,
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
