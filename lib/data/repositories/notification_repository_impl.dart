import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

import '../../domain/entities/entities.dart';
import '../../domain/repositories/notification_repository.dart';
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
    if (userId.isEmpty) {
      _logger.warn('getUnreadNotifications: userId vacío, retornando lista vacía');
      return [];
    }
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
    final userId = _getCurrentUserId();
    _logger.debug('getAllNotifications', ctx: {
      'limit': limit,
      'offset': offset,
      'userId': userId.isEmpty ? '<empty>' : userId.substring(0, 8),
    });

    if (userId.isEmpty) {
      _logger.warn(
        'getAllNotifications: userId vacío - posible race condition en inicialización',
      );
      return [];
    }
    return _remoteDataSource.fetchAllNotifications(
      userId: userId,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<int> getUnreadCount() async {
    final userId = _getCurrentUserId();
    if (userId.isEmpty) {
      _logger.warn('getUnreadCount: userId vacío, retornando 0');
      return 0;
    }
    return _remoteDataSource.fetchUnreadCount(userId);
  }

  @override
  Future<bool> markAsRead(int notificationId) async {
    _logger.debug('markAsRead', ctx: {'notificationId': notificationId});

    final userId = _getCurrentUserId();
    if (userId.isEmpty) {
      _logger.warn('markAsRead: userId vacío');
      return false;
    }
    final result = await _remoteDataSource.markAsRead(
      notificationId: notificationId,
      userId: userId,
    );

    // Actualizar contador si hay stream activo
    if (result && _unreadCountController != null) {
      unawaited(_refreshUnreadCount());
    }

    return result;
  }

  @override
  Future<int> markAllAsRead() async {
    _logger.debug('markAllAsRead');

    final userId = _getCurrentUserId();
    if (userId.isEmpty) {
      _logger.warn('markAllAsRead: userId vacío');
      return 0;
    }
    final count = await _remoteDataSource.markAllAsRead(userId);

    // Actualizar contador
    if (_unreadCountController != null) {
      _unreadCountController!.add(0);
    }

    return count;
  }

  @override
  Future<bool> deleteNotification(int notificationId) async {
    _logger.debug('deleteNotification', ctx: {'id': notificationId});

    final userId = _getCurrentUserId();
    if (userId.isEmpty) {
      _logger.warn('deleteNotification: userId vacío');
      return false;
    }

    final result = await _remoteDataSource.deleteNotification(
      notificationId: notificationId,
      userId: userId,
    );

    // Actualizar contador si hay stream activo
    if (result && _unreadCountController != null) {
      unawaited(_refreshUnreadCount());
    }

    return result;
  }

  @override
  Future<int> deleteAllNotifications() async {
    _logger.debug('deleteAllNotifications');

    final userId = _getCurrentUserId();
    if (userId.isEmpty) {
      _logger.warn('deleteAllNotifications: userId vacío');
      return 0;
    }

    final count = await _remoteDataSource.deleteAllNotifications(userId);

    // Actualizar contador
    if (_unreadCountController != null) {
      _unreadCountController!.add(0);
    }

    return count;
  }

  @override
  Future<int> deleteReadNotifications() async {
    _logger.debug('deleteReadNotifications');

    final userId = _getCurrentUserId();
    if (userId.isEmpty) {
      _logger.warn('deleteReadNotifications: userId vacío');
      return 0;
    }

    final count = await _remoteDataSource.deleteReadNotifications(userId);

    // No cambiar contador (solo se eliminaron las ya leídas)

    return count;
  }

  @override
  Stream<AppNotification> watchNotifications() {
    _logger.debug('watchNotifications');

    final userId = _getCurrentUserId();
    if (userId.isEmpty) {
      _logger.warn('watchNotifications: userId vacío, retornando stream vacío');
      return const Stream.empty();
    }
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
