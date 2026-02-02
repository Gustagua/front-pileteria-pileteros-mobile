import '../entities/notification.dart';

/// Repositorio de notificaciones del dominio.
///
/// Maneja la obtención y gestión de notificaciones in-app.
abstract interface class NotificationRepository {
  /// Obtiene las notificaciones no leídas del usuario actual.
  ///
  /// [limit] es el número máximo de notificaciones a obtener.
  /// Ordenadas por prioridad (descendente) y fecha (descendente).
  Future<List<AppNotification>> getUnreadNotifications({int limit = 50});

  /// Obtiene todas las notificaciones del usuario actual.
  ///
  /// [limit] es el número máximo de notificaciones a obtener.
  /// [offset] para paginación.
  Future<List<AppNotification>> getAllNotifications({
    int limit = 50,
    int offset = 0,
  });

  /// Obtiene el conteo de notificaciones no leídas.
  Future<int> getUnreadCount();

  /// Marca una notificación como leída.
  ///
  /// Retorna `true` si se marcó correctamente.
  Future<bool> markAsRead(int notificationId);

  /// Marca todas las notificaciones como leídas.
  ///
  /// Retorna el número de notificaciones marcadas.
  Future<int> markAllAsRead();

  /// Elimina una notificación.
  ///
  /// Retorna `true` si se eliminó correctamente.
  Future<bool> deleteNotification(int notificationId);

  /// Elimina todas las notificaciones.
  ///
  /// Retorna el número de notificaciones eliminadas.
  Future<int> deleteAllNotifications();

  /// Elimina solo las notificaciones leídas.
  ///
  /// Retorna el número de notificaciones eliminadas.
  Future<int> deleteReadNotifications();

  /// Stream de nuevas notificaciones (realtime).
  ///
  /// Emite notificaciones nuevas conforme llegan.
  Stream<AppNotification> watchNotifications();

  /// Stream del conteo de no leídas (realtime).
  ///
  /// Útil para badges en la UI.
  Stream<int> watchUnreadCount();

  /// Cancela las suscripciones realtime.
  Future<void> dispose();
}
