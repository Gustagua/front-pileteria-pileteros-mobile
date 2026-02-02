// lib/data/repositories/queued_notification_repository.dart
//
// Decorator que añade retry con cola y cache local a las operaciones de notificaciones.
// Si una operación falla, se encola para reintento posterior.
// El cache local permite UI optimista aunque no haya conexión.

import 'package:gpg/domain/entities/notification.dart';
import 'package:gpg/domain/repositories/notification_repository.dart';
import 'package:gpg/infra/cache/notification_local_cache.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/queue/models/notification_retry_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';

/// Repositorio de notificaciones con soporte de cola y cache local para UI offline.
///
/// Este decorator envuelve un [NotificationRepository] y añade:
/// - Cache local para UI optimista (ver cambios sin conexión)
/// - Retry automático si la operación falla
/// - Retorno optimista para UX fluido
/// - Persistencia de acciones pendientes en Hive
///
/// Ejemplo:
/// ```dart
/// final baseRepo = NotificationRepositoryImpl(...);
/// final queuedRepo = QueuedNotificationRepository(
///   inner: baseRepo,
///   queueBox: hiveConfig.notificationRetryQueueBox,
///   localCache: NotificationLocalCache(...),
///   logger: logger,
/// );
/// ```
class QueuedNotificationRepository implements NotificationRepository {
  QueuedNotificationRepository({
    required NotificationRepository inner,
    required Box<NotificationRetryItem> queueBox,
    required NotificationLocalCache localCache,
    required LoggerPort logger,
    required String Function() getUserId,
  })  : _inner = inner,
        _queueBox = queueBox,
        _localCache = localCache,
        _logger = logger,
        _getUserId = getUserId;

  final NotificationRepository _inner;
  final Box<NotificationRetryItem> _queueBox;
  final NotificationLocalCache _localCache;
  final LoggerPort _logger;
  final String Function() _getUserId;

  // ===========================================================================
  // Operaciones de lectura (aplican cache local)
  // ===========================================================================

  @override
  Future<List<AppNotification>> getUnreadNotifications({int limit = 50}) async {
    final notifications = await _inner.getUnreadNotifications(limit: limit);
    return _applyLocalState(notifications);
  }

  @override
  Future<List<AppNotification>> getAllNotifications({
    int limit = 50,
    int offset = 0,
  }) async {
    final notifications = await _inner.getAllNotifications(
      limit: limit,
      offset: offset,
    );
    return _applyLocalState(notifications);
  }

  @override
  Future<int> getUnreadCount() => _inner.getUnreadCount();

  @override
  Stream<AppNotification> watchNotifications() => _inner.watchNotifications();

  @override
  Stream<int> watchUnreadCount() => _inner.watchUnreadCount();

  @override
  Future<void> dispose() => _inner.dispose();

  /// Aplica el estado local a la lista de notificaciones.
  List<AppNotification> _applyLocalState(List<AppNotification> notifications) {
    return _localCache.applyLocalState<AppNotification>(
      notifications,
      getId: (n) => n.id,
      getIsRead: (n) => n.isRead,
      copyWithRead: (n, {required bool isRead}) => isRead
          ? n.copyWith(
              status: NotificationStatus.read,
              readAt: DateTime.now(),
            )
          : n,
    );
  }

  // ===========================================================================
  // Operaciones con retry y cache local (escritura)
  // ===========================================================================

  @override
  Future<bool> markAsRead(int notificationId) async {
    // Siempre actualizar cache local primero (optimistic UI)
    await _localCache.markAsReadLocally(notificationId);

    try {
      final result = await _inner.markAsRead(notificationId);
      if (result) {
        _logger.debug(
          'markAsRead exitoso',
          ctx: {'notificationId': notificationId},
        );
        // Limpiar cache local ya que el servidor tiene el estado correcto
        await _localCache.clearState(notificationId);
        return true;
      }
      // Si retorna false (no error pero no éxito), encolamos
      await _enqueue(
        NotificationRetryItem.markAsRead(
          notificationId: notificationId,
          userId: _getUserId(),
        ),
      );
      return true; // Retorno optimista
    } catch (e) {
      _logger.warn(
        'markAsRead falló, encolando para retry',
        ctx: {'notificationId': notificationId, 'error': e.toString()},
      );
      await _enqueue(
        NotificationRetryItem.markAsRead(
          notificationId: notificationId,
          userId: _getUserId(),
        ),
      );
      return true; // Retorno optimista para UX
    }
  }

  @override
  Future<int> markAllAsRead() async {
    // Registrar acción batch en cache local
    await _localCache.registerBatchAction(NotificationBatchActionType.markAllAsRead);

    try {
      final count = await _inner.markAllAsRead();
      _logger.debug('markAllAsRead exitoso', ctx: {'count': count});
      // Limpiar batch action ya que se sincronizó
      await _localCache.clearBatchAction();
      return count;
    } catch (e) {
      _logger.warn(
        'markAllAsRead falló, encolando para retry',
        ctx: {'error': e.toString()},
      );
      await _enqueue(
        NotificationRetryItem.markAllAsRead(userId: _getUserId()),
      );
      return 0; // No sabemos cuántas había, pero la acción queda pendiente
    }
  }

  @override
  Future<bool> deleteNotification(int notificationId) async {
    // Marcar como eliminada en cache local (optimistic UI)
    await _localCache.deleteLocally(notificationId);

    try {
      final result = await _inner.deleteNotification(notificationId);
      if (result) {
        _logger.debug(
          'deleteNotification exitoso',
          ctx: {'notificationId': notificationId},
        );
        // Limpiar cache local
        await _localCache.clearState(notificationId);
        return true;
      }
      await _enqueue(
        NotificationRetryItem.delete(
          notificationId: notificationId,
          userId: _getUserId(),
        ),
      );
      return true; // Retorno optimista
    } catch (e) {
      _logger.warn(
        'deleteNotification falló, encolando para retry',
        ctx: {'notificationId': notificationId, 'error': e.toString()},
      );
      await _enqueue(
        NotificationRetryItem.delete(
          notificationId: notificationId,
          userId: _getUserId(),
        ),
      );
      return true; // Retorno optimista
    }
  }

  @override
  Future<int> deleteAllNotifications() async {
    // Registrar acción batch en cache local
    await _localCache.registerBatchAction(NotificationBatchActionType.deleteAll);

    try {
      final count = await _inner.deleteAllNotifications();
      _logger.debug('deleteAllNotifications exitoso', ctx: {'count': count});
      // Limpiar todo el cache ya que se sincronizó
      await _localCache.clearAll();
      return count;
    } catch (e) {
      _logger.warn(
        'deleteAllNotifications falló, encolando para retry',
        ctx: {'error': e.toString()},
      );
      await _enqueue(
        NotificationRetryItem.deleteAll(userId: _getUserId()),
      );
      return 0;
    }
  }

  @override
  Future<int> deleteReadNotifications() async {
    // Registrar acción batch en cache local
    await _localCache.registerBatchAction(NotificationBatchActionType.deleteRead);

    try {
      final count = await _inner.deleteReadNotifications();
      _logger.debug('deleteReadNotifications exitoso', ctx: {'count': count});
      // Limpiar batch action
      await _localCache.clearBatchAction();
      return count;
    } catch (e) {
      _logger.warn(
        'deleteReadNotifications falló, encolando para retry',
        ctx: {'error': e.toString()},
      );
      await _enqueue(
        NotificationRetryItem.deleteRead(userId: _getUserId()),
      );
      return 0;
    }
  }

  // ===========================================================================
  // Gestión de cola
  // ===========================================================================

  /// Encola un item para retry posterior.
  Future<void> _enqueue(NotificationRetryItem item) async {
    await _queueBox.put(item.clientLocalId, item);
    _logger.info(
      'Acción de notificación encolada',
      ctx: {
        'action': item.action.name,
        'notificationId': item.notificationId,
        'clientLocalId': item.clientLocalId,
      },
    );
  }

  /// Obtiene el número de acciones pendientes.
  int get pendingCount => _queueBox.values
      .where((item) =>
          item.status == QueueStatus.pending ||
          item.status == QueueStatus.retrying)
      .length;

  /// Verifica si hay acciones pendientes.
  bool get hasPending => pendingCount > 0;
}
