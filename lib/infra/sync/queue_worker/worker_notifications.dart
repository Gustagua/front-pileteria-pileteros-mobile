// lib/infra/sync/queue_worker/worker_notifications.dart
//
// Notificaciones del worker (funciona desde isolate).

import 'dart:io';
import 'dart:ui';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Estados de notificación del worker.
enum WorkerNotificationType {
  waitingConnection,
  uploading,
  success,
  error,
}

/// Acciones de notificación.
class NotificationActions {
  static const String retryUpload = 'RETRY_UPLOAD';
  static const String cancelUpload = 'CANCEL_UPLOAD';
  static const String openApp = 'OPEN_APP';
}

/// Callback para acciones de notificación.
typedef NotificationActionCallback = void Function(String actionId);

/// Servicio de notificaciones para el worker.
///
/// Diseñado para funcionar desde un isolate de background.
class WorkerNotifications {
  WorkerNotifications._();

  static WorkerNotifications? _instance;
  static WorkerNotifications get instance => _instance ??= WorkerNotifications._();

  FlutterLocalNotificationsPlugin? _plugin;
  bool _initialized = false;
  
  /// Callback para acciones de notificación.
  /// Se invoca cuando el usuario toca un botón de acción.
  NotificationActionCallback? onActionPressed;

  static const _notificationId = 100;
  static const _channelId = 'gpg_upload_channel';
  static const _channelName = 'Subida de Reportes';
  static const _channelDesc = 'Estado de subida de reportes';

  /// Inicializa el plugin. Llamar al inicio del worker.
  Future<void> initialize() async {
    if (_initialized) return;

    _plugin = FlutterLocalNotificationsPlugin();

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _plugin!.initialize(
      initSettings,
      onDidReceiveNotificationResponse: _handleNotificationResponse,
    );

    // Crear canal en Android
    if (Platform.isAndroid) {
      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDesc,
        importance: Importance.low,
        showBadge: false,
      );

      await _plugin!
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);
    }

    _initialized = true;
  }
  
  /// Maneja respuestas de notificación (toques y acciones).
  void _handleNotificationResponse(NotificationResponse response) {
    final actionId = response.actionId;
    if (actionId != null && actionId.isNotEmpty) {
      onActionPressed?.call(actionId);
    } else if (response.notificationResponseType == 
               NotificationResponseType.selectedNotification) {
      // El usuario tocó la notificación (no un botón)
      onActionPressed?.call(NotificationActions.openApp);
    }
  }

  /// Muestra notificación de "Esperando conexión" con botón de reintentar.
  Future<void> showWaitingConnection({required int pendingCount}) async {
    await _show(
      title: 'Esperando conexión',
      body: pendingCount == 1
          ? '1 reporte pendiente de subir'
          : '$pendingCount reportes pendientes de subir',
      ongoing: true,
      importance: Importance.low,
      actions: [
        const AndroidNotificationAction(
          NotificationActions.retryUpload,
          'Reintentar ahora',
          showsUserInterface: true,
        ),
      ],
    );
  }

  /// Muestra notificación de "Subiendo reportes" con progreso.
  Future<void> showUploading({
    required int current,
    required int total,
  }) async {
    await _show(
      title: 'Subiendo reportes',
      body: '$current de $total',
      ongoing: true,
      showProgress: true,
      progress: current,
      maxProgress: total,
      importance: Importance.low,
    );
  }

  /// Muestra notificación de éxito.
  Future<void> showSuccess({required int count}) async {
    await _show(
      title: 'Reportes subidos correctamente',
      body: count == 1 ? '1 reporte enviado' : '$count reportes enviados',
      ongoing: false,
      importance: Importance.defaultImportance,
      color: const Color(0xFF4CAF50), // Verde
    );

    // Auto-cancelar después de 5 segundos
    Future.delayed(const Duration(seconds: 5), cancel);
  }

  /// Muestra notificación de error.
  Future<void> showError({
    int failedCount = 1,
    String? message,
  }) async {
    await _show(
      title: 'Error al subir reportes',
      body: message ?? 
          (failedCount == 1
              ? '1 reporte falló - Tocá para ver detalles'
              : '$failedCount reportes fallaron - Tocá para ver detalles'),
      ongoing: false,
      importance: Importance.high,
      color: const Color(0xFFF44336), // Rojo
    );
  }

  /// Cancela la notificación.
  Future<void> cancel() async {
    await _plugin?.cancel(_notificationId);
  }

  Future<void> _show({
    required String title,
    required String body,
    required bool ongoing,
    Importance importance = Importance.low,
    bool showProgress = false,
    int progress = 0,
    int maxProgress = 100,
    Color? color,
    List<AndroidNotificationAction>? actions,
  }) async {
    if (!_initialized || _plugin == null) return;

    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: importance,
      priority: importance == Importance.high ? Priority.high : Priority.low,
      ongoing: ongoing,
      autoCancel: !ongoing,
      showProgress: showProgress,
      maxProgress: maxProgress,
      progress: progress,
      icon: '@mipmap/ic_launcher',
      color: color ?? const Color(0xFF00ACC1), // GustaguaColors.primaryCyan
      actions: actions,
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
    );

    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    await _plugin!.show(_notificationId, title, body, details);
  }
}
