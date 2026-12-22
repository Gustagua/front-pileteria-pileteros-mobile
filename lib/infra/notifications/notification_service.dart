import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:gustagua_core/gustagua_core.dart' show ConsoleLogger;
import 'package:permission_handler/permission_handler.dart';

/// Servicio de notificaciones locales para mostrar estado de subida de reportes.
///
/// Funcionalidades:
/// - Notificación de progreso cuando hay reportes en cola
/// - Notificación de éxito cuando todos se subieron
/// - Notificación de error cuando hay fallos
/// - Solicitud de permisos en Android 13+
class NotificationService {
  NotificationService._();
  
  static final NotificationService instance = NotificationService._();
  
  final _logger = ConsoleLogger(tag: 'Notifications');
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _isInitialized = false;
  
  /// ID fijo para la notificación de progreso de cola (permite actualizar)
  static const int queueProgressNotificationId = 1;
  
  /// Channel ID para notificaciones de sincronización
  static const String uploadChannelId = 'gpg_upload_channel';
  static const String uploadChannelName = 'Subida de Reportes';
  static const String uploadChannelDescription = 'Notificaciones sobre el estado de subida de reportes';

  /// Inicializa el plugin de notificaciones.
  /// Debe llamarse al inicio de la app.
  Future<void> initialize() async {
    if (_isInitialized) return;
    
    // Android initialization
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    
    // iOS initialization
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );
    
    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );
    
    // Crear el canal de notificaciones en Android
    if (Platform.isAndroid) {
      await _createNotificationChannel();
    }
    
    _isInitialized = true;
  }
  
  Future<void> _createNotificationChannel() async {
    const channel = AndroidNotificationChannel(
      uploadChannelId,
      uploadChannelName,
      description: uploadChannelDescription,
      importance: Importance.low, // Para no molestar mucho
      showBadge: false,
    );
    
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
  }
  
  void _onNotificationTapped(NotificationResponse response) {
    // El usuario tocó la notificación
    // Podríamos navegar a la vista de debug de cola
    _logger.debug('Notification tapped', ctx: {'payload': response.payload});
  }

  /// Solicita permisos de notificación.
  /// Retorna true si fueron concedidos.
  Future<bool> requestPermissions() async {
    if (Platform.isAndroid) {
      // Android 13+ requiere solicitar permiso explícitamente
      final status = await Permission.notification.request();
      return status.isGranted;
    } else if (Platform.isIOS) {
      final result = await _plugin
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          );
      return result ?? false;
    }
    return true;
  }
  
  /// Verifica si los permisos de notificación están concedidos.
  Future<bool> hasPermission() async {
    if (Platform.isAndroid) {
      return await Permission.notification.isGranted;
    }
    return true;
  }

  /// Muestra notificación de progreso de cola.
  /// Se actualiza si ya existe.
  Future<void> showQueueProgress({
    required int pending,
    required int uploading,
    required int failed,
  }) async {
    if (!_isInitialized) return;
    
    final total = pending + uploading + failed;
    if (total == 0) {
      await cancelQueueNotification();
      return;
    }
    
    String title;
    String body;
    
    if (uploading > 0) {
      title = 'Subiendo reportes...';
      body = uploading == 1 
          ? 'Subiendo 1 reporte' 
          : 'Subiendo $uploading reportes';
      if (pending > 0) {
        body += ', $pending en cola';
      }
    } else if (failed > 0) {
      title = 'Reportes con error';
      body = failed == 1
          ? '1 reporte falló - Tocá para reintentar'
          : '$failed reportes fallaron - Tocá para reintentar';
    } else if (pending > 0) {
      title = 'Reportes pendientes';
      body = pending == 1
          ? '1 reporte esperando conexión'
          : '$pending reportes esperando conexión';
    } else {
      return;
    }
    
    final androidDetails = AndroidNotificationDetails(
      uploadChannelId,
      uploadChannelName,
      channelDescription: uploadChannelDescription,
      importance: Importance.low,
      priority: Priority.low,
      ongoing: uploading > 0, // No dismissable mientras sube
      autoCancel: false,
      showProgress: uploading > 0,
      maxProgress: total,
      progress: uploading > 0 ? pending : 0,
      icon: '@mipmap/ic_launcher',
      color: const Color(0xFF00ACC1), // GustaguaColors.primaryCyan
    );
    
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
    );
    
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    
    await _plugin.show(
      queueProgressNotificationId,
      title,
      body,
      details,
      payload: 'queue_progress',
    );
  }
  
  /// Muestra notificación de éxito al completar todos los reportes.
  Future<void> showUploadSuccess({int count = 1}) async {
    if (!_isInitialized) return;
    
    // Primero cancelamos la de progreso
    await cancelQueueNotification();
    
    const androidDetails = AndroidNotificationDetails(
      uploadChannelId,
      uploadChannelName,
      channelDescription: uploadChannelDescription,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      autoCancel: true,
      icon: '@mipmap/ic_launcher',
      color: Color(0xFF4CAF50), // Verde
    );
    
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );
    
    const details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    
    await _plugin.show(
      queueProgressNotificationId + 1, // ID diferente para no sobreescribir
      '¡Reportes enviados!',
      count == 1 
          ? 'Tu reporte se subió correctamente'
          : '$count reportes se subieron correctamente',
      details,
      payload: 'upload_success',
    );
  }
  
  /// Muestra notificación de error.
  Future<void> showUploadError({required String message}) async {
    if (!_isInitialized) return;
    
    const androidDetails = AndroidNotificationDetails(
      uploadChannelId,
      uploadChannelName,
      channelDescription: uploadChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      autoCancel: true,
      icon: '@mipmap/ic_launcher',
      color: Color(0xFFF44336), // Rojo
    );
    
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );
    
    const details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    
    await _plugin.show(
      queueProgressNotificationId + 2,
      'Error al subir reporte',
      message,
      details,
      payload: 'upload_error',
    );
  }
  
  /// Cancela la notificación de progreso de cola.
  Future<void> cancelQueueNotification() async {
    if (!_isInitialized) return;
    await _plugin.cancel(queueProgressNotificationId);
  }
  
  /// Cancela todas las notificaciones de la app.
  Future<void> cancelAll() async {
    if (!_isInitialized) return;
    await _plugin.cancelAll();
  }
}
