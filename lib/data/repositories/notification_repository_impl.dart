import 'dart:async';

import '../../domain/entities/notification.dart';
import '../../domain/repositories/notification_repository.dart';
import '../../infra/logging/logger_port.dart';
import '../datasources/notification_datasource.dart';

/// Implementación de NotificationRepository.
///
/// Coordina acceso a notificaciones in-app via el datasource remoto.
class NotificationRepositoryImpl implements NotificationRepository {
  NotificationRepositoryImpl({
    required NotificationRemoteDataSource remoteDataSource,
    required String Function() getCurrentUserId,
    LoggerPort? logger,
  })  : _remoteDataSource = remoteDataSource,
        _getCurrentUserId = getCurrentUserId,
        _logger = logger ?? const NullLogger();

  final NotificationRemoteDataSource _remoteDataSource;
  final String Function() _getCurrentUserId;
  final LoggerPort _logger;

  StreamController<int>? _unreadCountController;
  StreamSubscription<AppNotification>? _notificationSubscription;

  @override
  Future<List<AppNotification>> getUnreadNotifications({int limit = 50}) async {
    _logger.debug('getUnreadNotifications', ctx: {'limit': limit});

    final userId = _getCurrentUserId();
    return _remoteDataSource.fetchUnreadNotifications(
      userId: userId,
      limit: limit,
    );
  }

  @override
  Future<List<AppNotification>> getAllNotifications({
    int limit = 50,
    int offset = 0,
  }) async {
    _logger.debug('getAllNotifications', ctx: {'limit': limit, 'offset': offset});

    final userId = _getCurrentUserId();
    return _remoteDataSource.fetchAllNotifications(
      userId: userId,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<int> getUnreadCount() async {
    final userId = _getCurrentUserId();
    return _remoteDataSource.fetchUnreadCount(userId);
  }

  @override
  Future<bool> markAsRead(int notificationId) async {
    _logger.debug('markAsRead', ctx: {'notificationId': notificationId});

    final userId = _getCurrentUserId();
    final result = await _remoteDataSource.markAsRead(
      notificationId: notificationId,
      userId: userId,
    );

    // Actualizar contador si hay stream activo
    if (result && _unreadCountController != null) {
      _refreshUnreadCount();
    }

    return result;
  }

  @override
  Future<int> markAllAsRead() async {
    _logger.debug('markAllAsRead');

    final userId = _getCurrentUserId();
    final count = await _remoteDataSource.markAllAsRead(userId);

    // Actualizar contador
    if (_unreadCountController != null) {
      _unreadCountController!.add(0);
    }

    return count;
  }

  @override
  Stream<AppNotification> watchNotifications() {
    _logger.debug('watchNotifications');

    final userId = _getCurrentUserId();
    final stream = _remoteDataSource.subscribeToNotifications(userId);

    // También actualizar contador cuando llega una nueva
    _notificationSubscription?.cancel();
    _notificationSubscription = stream.listen((_) {
      _refreshUnreadCount();
    });

    return stream;
  }

  @override
  Stream<int> watchUnreadCount() {
    _logger.debug('watchUnreadCount');

    _unreadCountController ??= StreamController<int>.broadcast(
      onListen: _refreshUnreadCount,
    );

    // Iniciar también el watch de notificaciones para actualizaciones
    watchNotifications();

    return _unreadCountController!.stream;
  }

  Future<void> _refreshUnreadCount() async {
    try {
      final count = await getUnreadCount();
      _unreadCountController?.add(count);
    } catch (e) {
      _logger.error('Error refreshing unread count', ctx: {'error': e.toString()});
    }
  }

  @override
  Future<void> dispose() async {
    _logger.debug('dispose');

    await _notificationSubscription?.cancel();
    _notificationSubscription = null;

    await _unreadCountController?.close();
    _unreadCountController = null;

    await _remoteDataSource.unsubscribe();
  }
}
