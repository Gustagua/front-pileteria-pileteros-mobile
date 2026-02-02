// lib/infra/sync/queue/models/notification_retry_item.dart
//
// Modelo Hive para items de cola de retry de notificaciones.

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../queue_status.dart';

part 'notification_retry_item.g.dart';

/// Item de cola para retry de acciones de notificación.
///
/// Cuando falla marcar como leída, eliminar, etc., se encola para retry.
@HiveType(typeId: 62)
class NotificationRetryItem extends HiveObject {
  NotificationRetryItem({
    required this.clientLocalId,
    required this.notificationId,
    required this.userId,
    required this.action,
    this.status = QueueStatus.pending,
    this.attemptCount = 0,
    this.nextRetryAt,
    this.lastError,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Factory para marcar como leída.
  factory NotificationRetryItem.markAsRead({
    required int notificationId,
    required String userId,
  }) {
    return NotificationRetryItem(
      clientLocalId: const Uuid().v4(),
      notificationId: notificationId,
      userId: userId,
      action: NotificationRetryAction.markAsRead,
    );
  }

  /// Factory para eliminar.
  factory NotificationRetryItem.delete({
    required int notificationId,
    required String userId,
  }) {
    return NotificationRetryItem(
      clientLocalId: const Uuid().v4(),
      notificationId: notificationId,
      userId: userId,
      action: NotificationRetryAction.delete,
    );
  }

  /// Factory para marcar todas como leídas.
  factory NotificationRetryItem.markAllAsRead({
    required String userId,
  }) {
    return NotificationRetryItem(
      clientLocalId: const Uuid().v4(),
      notificationId: 0, // No aplica para esta acción
      userId: userId,
      action: NotificationRetryAction.markAllAsRead,
    );
  }

  /// Factory para eliminar todas.
  factory NotificationRetryItem.deleteAll({
    required String userId,
  }) {
    return NotificationRetryItem(
      clientLocalId: const Uuid().v4(),
      notificationId: 0, // No aplica para esta acción
      userId: userId,
      action: NotificationRetryAction.deleteAll,
    );
  }

  /// Factory para eliminar solo las leídas.
  factory NotificationRetryItem.deleteRead({
    required String userId,
  }) {
    return NotificationRetryItem(
      clientLocalId: const Uuid().v4(),
      notificationId: 0, // No aplica para esta acción
      userId: userId,
      action: NotificationRetryAction.deleteRead,
    );
  }

  /// ID único del item en la cola.
  @HiveField(0)
  final String clientLocalId;

  /// ID de la notificación.
  @HiveField(1)
  final int notificationId;

  /// ID del usuario.
  @HiveField(2)
  final String userId;

  /// Acción a realizar.
  @HiveField(3)
  final NotificationRetryAction action;

  /// Estado de sincronización.
  @HiveField(4)
  QueueStatus status;

  /// Número de intentos de sincronización.
  @HiveField(5)
  int attemptCount;

  /// Cuándo reintentar.
  @HiveField(6)
  DateTime? nextRetryAt;

  /// Último error.
  @HiveField(7)
  String? lastError;

  /// Fecha de creación en la cola.
  @HiveField(8)
  final DateTime createdAt;

  /// Crea una copia con campos actualizados.
  NotificationRetryItem copyWith({
    QueueStatus? status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
  }) {
    return NotificationRetryItem(
      clientLocalId: clientLocalId,
      notificationId: notificationId,
      userId: userId,
      action: action,
      status: status ?? this.status,
      attemptCount: attemptCount ?? this.attemptCount,
      nextRetryAt: nextRetryAt ?? this.nextRetryAt,
      lastError: lastError ?? this.lastError,
      createdAt: createdAt,
    );
  }

  @override
  String toString() =>
      'NotificationRetryItem(notificationId: $notificationId, action: $action, status: $status)';
}

/// Acción a realizar sobre una notificación.
@HiveType(typeId: 63)
enum NotificationRetryAction {
  @HiveField(0)
  markAsRead,

  @HiveField(1)
  delete,

  @HiveField(2)
  markAllAsRead,

  @HiveField(3)
  deleteAll,

  @HiveField(4)
  deleteRead,
}
