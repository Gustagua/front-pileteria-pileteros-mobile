import '../../domain/entities/notification.dart';

/// DataSource remoto para notificaciones (Supabase).
abstract interface class NotificationRemoteDataSource {
  /// Obtiene notificaciones no leídas.
  Future<List<AppNotification>> fetchUnreadNotifications({
    required String userId,
    int limit = 50,
  });

  /// Obtiene todas las notificaciones.
  Future<List<AppNotification>> fetchAllNotifications({
    required String userId,
    int limit = 50,
    int offset = 0,
  });

  /// Obtiene el conteo de no leídas.
  Future<int> fetchUnreadCount(String userId);

  /// Marca una notificación como leída.
  Future<bool> markAsRead({
    required int notificationId,
    required String userId,
  });

  /// Marca todas como leídas.
  Future<int> markAllAsRead(String userId);

  /// Elimina una notificación.
  Future<bool> deleteNotification({
    required int notificationId,
    required String userId,
  });

  /// Elimina todas las notificaciones.
  Future<int> deleteAllNotifications(String userId);

  /// Elimina solo las notificaciones leídas.
  Future<int> deleteReadNotifications(String userId);

  /// Stream de nuevas notificaciones (Supabase Realtime).
  Stream<AppNotification> subscribeToNotifications(String userId);

  /// Cancela suscripciones.
  Future<void> unsubscribe();
}
