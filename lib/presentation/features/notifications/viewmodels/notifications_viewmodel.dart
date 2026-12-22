// lib/presentation/features/notifications/viewmodels/notifications_viewmodel.dart
//
// ViewModel para la feature de notificaciones in-app.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

import '../../../../domain/entities/entities.dart';
import '../../../../domain/repositories/notification_repository.dart';
import '../../../../infra/notifications/notification_sync_service.dart';

/// Estado de carga de la lista de notificaciones.
enum NotificationsLoadState {
  initial,
  loading,
  loaded,
  loadingMore,
  error,
  /// Sin conexión a internet.
  noConnection,
}

/// ViewModel para la pantalla de notificaciones.
///
/// Maneja:
/// - Lista paginada de notificaciones
/// - Conteo de no leídas (badge)
/// - Marcar como leída
/// - Marcar todas como leídas
class NotificationsViewModel extends ChangeNotifier {
  NotificationsViewModel({
    required NotificationRepository repository,
    required NotificationSyncService syncService,
    LoggerPort? logger,
  })  : _repository = repository,
        _syncService = syncService,
        _logger = logger ?? const NullLogger();

  final NotificationRepository _repository;
  final NotificationSyncService _syncService;
  final LoggerPort _logger;

  // Estado
  NotificationsLoadState _loadState = NotificationsLoadState.initial;
  final List<AppNotification> _notifications = [];
  int _unreadCount = 0;
  String? _errorMessage;
  bool _hasMore = true;

  // Paginación
  static const int _pageSize = 20;
  int _offset = 0;

  // Suscripciones
  StreamSubscription<int>? _unreadCountSubscription;
  StreamSubscription<AppNotification>? _newNotificationSubscription;

  // ══════════════════════════════════════════════════════════════════════════
  // GETTERS
  // ══════════════════════════════════════════════════════════════════════════

  NotificationsLoadState get loadState => _loadState;
  List<AppNotification> get notifications => List.unmodifiable(_notifications);
  int get unreadCount => _unreadCount;
  String? get errorMessage => _errorMessage;
  bool get hasMore => _hasMore;
  bool get isLoading =>
      _loadState == NotificationsLoadState.loading ||
      _loadState == NotificationsLoadState.loadingMore;

  // ══════════════════════════════════════════════════════════════════════════
  // LIFECYCLE
  // ══════════════════════════════════════════════════════════════════════════

  /// Inicializa el ViewModel y carga datos iniciales.
  Future<void> init() async {
    // Escuchar cambios en el conteo
    _unreadCount = _syncService.unreadCount;

    _unreadCountSubscription = _syncService.unreadCountStream.listen((count) {
      _unreadCount = count;
      notifyListeners();
    });

    // Escuchar nuevas notificaciones para agregarlas al inicio
    _newNotificationSubscription =
        _syncService.newNotificationStream.listen((notification) {
      _notifications.insert(0, notification);
      notifyListeners();
    });

    // Cargar lista inicial
    await loadNotifications();
  }

  @override
  void dispose() {
    _unreadCountSubscription?.cancel();
    _newNotificationSubscription?.cancel();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ACTIONS
  // ══════════════════════════════════════════════════════════════════════════

  /// Carga la lista inicial de notificaciones.
  Future<void> loadNotifications() async {
    if (_loadState == NotificationsLoadState.loading) return;

    _loadState = NotificationsLoadState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      _offset = 0;
      final notifications = await _repository.getAllNotifications(
        limit: _pageSize,
        offset: 0,
      );

      _notifications.clear();
      _notifications.addAll(notifications);
      _hasMore = notifications.length >= _pageSize;
      _loadState = NotificationsLoadState.loaded;
    } on SocketException catch (_) {
      _errorMessage = 'Esta funcionalidad requiere conexión a internet';
      _loadState = NotificationsLoadState.noConnection;
    } catch (e) {
      _logger.error('Error loading notifications', ctx: {'error': e.toString()});
      // Detectar si es error de conexión por mensaje
      if (e.toString().contains('SocketException') ||
          e.toString().contains('connection') ||
          e.toString().contains('network')) {
        _errorMessage = 'Esta funcionalidad requiere conexión a internet';
        _loadState = NotificationsLoadState.noConnection;
      } else {
        _errorMessage = 'Error cargando notificaciones';
        _loadState = NotificationsLoadState.error;
      }
    }

    notifyListeners();
  }

  /// Carga más notificaciones (paginación).
  Future<void> loadMore() async {
    if (_loadState == NotificationsLoadState.loadingMore || !_hasMore) return;

    _loadState = NotificationsLoadState.loadingMore;
    notifyListeners();

    try {
      _offset += _pageSize;
      final notifications = await _repository.getAllNotifications(
        limit: _pageSize,
        offset: _offset,
      );

      _notifications.addAll(notifications);
      _hasMore = notifications.length >= _pageSize;
      _loadState = NotificationsLoadState.loaded;
    } catch (e) {
      _logger.error('Error loading more notifications', ctx: {
        'error': e.toString(),
      });
      // No cambiar a error, solo dejar de cargar más
      _hasMore = false;
      _loadState = NotificationsLoadState.loaded;
    }

    notifyListeners();
  }

  /// Refresca la lista completa.
  Future<void> refresh() async {
    await loadNotifications();
    await _syncService.refresh();
  }

  /// Marca una notificación como leída.
  Future<void> markAsRead(int notificationId) async {
    // Optimistic update
    final index = _notifications.indexWhere((n) => n.id == notificationId);
    if (index != -1) {
      final notification = _notifications[index];
      if (!notification.isRead) {
        _notifications[index] = notification.copyWith(
          status: NotificationStatus.read,
          readAt: DateTime.now(),
        );
        _syncService.decrementUnreadCount();
        notifyListeners();
      }
    }

    // Update en servidor
    try {
      await _repository.markAsRead(notificationId);
    } catch (e) {
      _logger.warn('Error marking as read', ctx: {'error': e.toString()});
      // Revertir optimistic update en error
      await loadNotifications();
    }
  }

  /// Marca todas como leídas.
  Future<void> markAllAsRead() async {
    // Optimistic update
    final now = DateTime.now();
    for (var i = 0; i < _notifications.length; i++) {
      if (!_notifications[i].isRead) {
        _notifications[i] = _notifications[i].copyWith(
          status: NotificationStatus.read,
          readAt: now,
        );
      }
    }
    _syncService.markAllAsReadLocally();
    notifyListeners();

    // Update en servidor
    try {
      await _repository.markAllAsRead();
    } catch (e) {
      _logger.warn('Error marking all as read', ctx: {'error': e.toString()});
      await loadNotifications();
    }
  }

  /// Elimina una notificación.
  Future<void> deleteNotification(int notificationId) async {
    // Optimistic update - guardar para posible rollback
    final index = _notifications.indexWhere((n) => n.id == notificationId);
    if (index == -1) return;

    final removedNotification = _notifications[index];
    final wasUnread = !removedNotification.isRead;

    _notifications.removeAt(index);
    if (wasUnread) {
      _syncService.decrementUnreadCount();
    }
    notifyListeners();

    // Delete en servidor
    try {
      await _repository.deleteNotification(notificationId);
    } catch (e) {
      _logger.warn('Error deleting notification', ctx: {
        'id': notificationId,
        'error': e.toString(),
      });
      // Revertir optimistic update
      _notifications.insert(index, removedNotification);
      if (wasUnread) {
        _syncService.incrementUnreadCount();
      }
      notifyListeners();
    }
  }

  /// Elimina todas las notificaciones.
  Future<void> deleteAllNotifications() async {
    // Guardar estado para rollback
    final oldNotifications = List<AppNotification>.from(_notifications);
    final oldUnreadCount = _unreadCount;

    // Optimistic update
    _notifications.clear();
    _syncService.markAllAsReadLocally();
    notifyListeners();

    // Delete en servidor
    try {
      await _repository.deleteAllNotifications();
      _logger.info('Todas las notificaciones eliminadas');
    } catch (e) {
      _logger.warn('Error deleting all notifications', ctx: {
        'error': e.toString(),
      });
      // Revertir
      _notifications.addAll(oldNotifications);
      // Restaurar contador
      for (var i = 0; i < oldUnreadCount; i++) {
        _syncService.incrementUnreadCount();
      }
      notifyListeners();
    }
  }

  /// Elimina solo las notificaciones leídas.
  Future<void> deleteReadNotifications() async {
    // Guardar notificaciones leídas para rollback
    final readNotifications = _notifications.where((n) => n.isRead).toList();

    // Optimistic update - remover las leídas
    _notifications.removeWhere((n) => n.isRead);
    notifyListeners();

    // Delete en servidor
    try {
      await _repository.deleteReadNotifications();
      _logger.info('Notificaciones leídas eliminadas', ctx: {
        'count': readNotifications.length,
      });
    } catch (e) {
      _logger.warn('Error deleting read notifications', ctx: {
        'error': e.toString(),
      });
      // Revertir - agregar de vuelta las leídas
      _notifications.addAll(readNotifications);
      // Re-ordenar por fecha
      _notifications.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      notifyListeners();
    }
  }
}
