// lib/data/repositories/queued_notification_repository.dart
//
// Decorator que añade retry con cola a las operaciones de notificaciones.
// Si una operación falla, se encola para reintento posterior.

import 'package:gpg/domain/entities/notification.dart';
import 'package:gpg/domain/repositories/notification_repository.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/queue/models/notification_retry_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';

/// Repositorio de notificaciones con soporte de cola para operaciones offline.
///
/// Este decorator envuelve un [NotificationRepository] y añade:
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
///   logger: logger,
/// );
/// ```
class QueuedNotificationRepository implements NotificationRepository {
  QueuedNotificationRepository({
    required NotificationRepository inner,
    required Box<NotificationRetryItem> queueBox,
    required LoggerPort logger,
    required String Function() getUserId,
  })  : _inner = inner,
        _queueBox = queueBox,
        _logger = logger,
        _getUserId = getUserId;

  final NotificationRepository _inner;
  final Box<NotificationRetryItem> _queueBox;
  final LoggerPort _logger;
  final String Function() _getUserId;

  // ===========================================================================
  // Operaciones delegadas sin retry (solo lectura)
  // ===========================================================================

  @override
  Future<List<AppNotification>> getUnreadNotifications({int limit = 50}) =>
      _inner.getUnreadNotifications(limit: limit);

  @override
  Future<List<AppNotification>> getAllNotifications({
    int limit = 50,
    int offset = 0,
  }) =>
      _inner.getAllNotifications(limit: limit, offset: offset);

  @override
  Future<int> getUnreadCount() => _inner.getUnreadCount();

  @override
  Stream<AppNotification> watchNotifications() => _inner.watchNotifications();

  @override
  Stream<int> watchUnreadCount() => _inner.watchUnreadCount();

  @override
  Future<void> dispose() => _inner.dispose();

  // ===========================================================================
  // Operaciones con retry (escritura)
  // ===========================================================================

  @override
  Future<bool> markAsRead(int notificationId) async {
    try {
      final result = await _inner.markAsRead(notificationId);
      if (result) {
        _logger.debug(
          'markAsRead exitoso',
          ctx: {'notificationId': notificationId},
        );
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
    try {
      final count = await _inner.markAllAsRead();
      _logger.debug('markAllAsRead exitoso', ctx: {'count': count});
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
    try {
      final result = await _inner.deleteNotification(notificationId);
      if (result) {
        _logger.debug(
          'deleteNotification exitoso',
          ctx: {'notificationId': notificationId},
        );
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
    try {
      final count = await _inner.deleteAllNotifications();
      _logger.debug('deleteAllNotifications exitoso', ctx: {'count': count});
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
    try {
      final count = await _inner.deleteReadNotifications();
      _logger.debug('deleteReadNotifications exitoso', ctx: {'count': count});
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
