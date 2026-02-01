import 'package:equatable/equatable.dart';

/// Prioridad de una notificación.
enum NotificationPriority {
  low,
  normal,
  high,
  critical;

  static NotificationPriority fromString(String value) {
    return NotificationPriority.values.firstWhere(
      (e) => e.name == value,
      orElse: () => NotificationPriority.normal,
    );
  }
}

/// Canal de entrega de notificación.
enum NotificationChannel {
  inapp,
  push,
  email,
  whatsapp,
  sms;

  static NotificationChannel fromString(String value) {
    return NotificationChannel.values.firstWhere(
      (e) => e.name == value,
      orElse: () => NotificationChannel.inapp,
    );
  }
}

/// Estado de una notificación.
enum NotificationStatus {
  pending,
  processing,
  sent,
  partial,
  failed,
  read;

  static NotificationStatus fromString(String value) {
    return NotificationStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => NotificationStatus.pending,
    );
  }
}

/// Entidad de notificación del dominio.
class AppNotification extends Equatable {
  /// ID único de la notificación.
  final int id;

  /// ID del usuario destinatario.
  final String recipientId;

  /// Título de la notificación.
  final String title;

  /// Cuerpo/mensaje de la notificación.
  final String body;

  /// Prioridad.
  final NotificationPriority priority;

  /// Categoría (ej: 'tareas', 'reportes', 'stock').
  final String? category;

  /// URL de acción (deep link).
  final String? actionUrl;

  /// Datos adicionales.
  final Map<String, dynamic>? data;

  /// Estado actual.
  final NotificationStatus status;

  /// Fecha de creación.
  final DateTime createdAt;

  /// Fecha de lectura (si fue leída).
  final DateTime? readAt;

  const AppNotification({
    required this.id,
    required this.recipientId,
    required this.title,
    required this.body,
    required this.priority,
    this.category,
    this.actionUrl,
    this.data,
    required this.status,
    required this.createdAt,
    this.readAt,
  });

  /// Si la notificación ha sido leída.
  bool get isRead => status == NotificationStatus.read || readAt != null;

  /// Si es de alta prioridad.
  bool get isHighPriority =>
      priority == NotificationPriority.high ||
      priority == NotificationPriority.critical;

  /// Copia con modificaciones.
  AppNotification copyWith({
    int? id,
    String? recipientId,
    String? title,
    String? body,
    NotificationPriority? priority,
    String? category,
    String? actionUrl,
    Map<String, dynamic>? data,
    NotificationStatus? status,
    DateTime? createdAt,
    DateTime? readAt,
  }) {
    return AppNotification(
      id: id ?? this.id,
      recipientId: recipientId ?? this.recipientId,
      title: title ?? this.title,
      body: body ?? this.body,
      priority: priority ?? this.priority,
      category: category ?? this.category,
      actionUrl: actionUrl ?? this.actionUrl,
      data: data ?? this.data,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      readAt: readAt ?? this.readAt,
    );
  }

  /// Crea desde JSON de Supabase.
  factory AppNotification.fromJson(Map<String, dynamic> json) {
    return AppNotification(
      id: json['id'] as int,
      recipientId: json['recipient_id'] as String,
      title: json['title'] as String,
      body: json['body'] as String,
      priority: NotificationPriority.fromString(json['priority'] as String),
      category: json['category'] as String?,
      actionUrl: json['action_url'] as String?,
      data: json['data'] as Map<String, dynamic>?,
      status: NotificationStatus.fromString(json['status'] as String),
      createdAt: DateTime.parse(json['created_at'] as String),
      readAt: json['read_at'] != null
          ? DateTime.parse(json['read_at'] as String)
          : null,
    );
  }

  @override
  List<Object?> get props => [
        id,
        recipientId,
        title,
        body,
        priority,
        category,
        actionUrl,
        data,
        status,
        createdAt,
        readAt,
      ];
}
