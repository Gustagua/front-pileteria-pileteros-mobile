// lib/infra/sync/foreground/plugin_upload_service_gateway.dart
//
// Servicio en primer plano de Android (tipo dataSync) con el servicio que trae
// flutter_local_notifications (`...flutterlocalnotifications.ForegroundService`,
// declarado en el manifiesto con `stopWithTask="true"`). El servicio no sube
// nada: solo mantiene vivo el proceso mientras el motor sigue corriendo donde
// siempre (sync-mobile.md §5.11).

import 'dart:ui' show Color;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'upload_progress.dart';
import 'upload_service_gateway.dart';

class PluginUploadServiceGateway implements UploadServiceGateway {
  PluginUploadServiceGateway({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  /// Mismo valor que `UploadServiceCleaner.NOTIFICATION_ID` en Kotlin: el lado
  /// nativo quita esta notificación cuando se destruye el motor de Flutter.
  static const int notificationId = 7001;

  static const String channelId = 'gpg_upload_service';
  static const String channelName = 'Envío de reportes en curso';
  static const String channelDescription =
      'Aviso fijo mientras la app envía reportes y fotos';

  /// Cuando el motor arranca, `NotificationService.initialize()` ya inicializó
  /// el plugin: acá no se vuelve a inicializar (pisaría sus callbacks).
  final FlutterLocalNotificationsPlugin _plugin;

  AndroidFlutterLocalNotificationsPlugin get _android {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) {
      throw UnsupportedError('El servicio en primer plano es solo de Android');
    }
    return android;
  }

  AndroidNotificationDetails _details(UploadNotificationContent c) =>
      AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        autoCancel: false,
        onlyAlertOnce: true,
        showProgress: true,
        maxProgress: 100,
        progress: c.percent ?? 0,
        indeterminate: c.percent == null,
        icon: '@mipmap/ic_launcher',
        color: const Color(0xFF00ACC1),
        category: AndroidNotificationCategory.progress,
      );

  @override
  Future<void> start(UploadNotificationContent content) async {
    final android = _android;
    await android.createNotificationChannel(
      const AndroidNotificationChannel(
        channelId,
        channelName,
        description: channelDescription,
        importance: Importance.low,
        showBadge: false,
      ),
    );
    await android.startForegroundService(
      notificationId,
      content.title,
      content.body,
      notificationDetails: _details(content),
      // Si el proceso muere, el sistema no revive el servicio: una notificación
      // «Enviando» sin motor detrás sería mentira.
      startType: AndroidServiceStartType.startNotSticky,
      foregroundServiceTypes: const {
        AndroidServiceForegroundType.foregroundServiceTypeDataSync,
      },
    );
  }

  @override
  Future<void> update(UploadNotificationContent content) async {
    await _plugin.show(
      notificationId,
      content.title,
      content.body,
      NotificationDetails(android: _details(content)),
    );
  }

  @override
  Future<void> stop() async {
    final android = _android;
    await android.stopForegroundService();
    await android.cancel(notificationId);
  }
}
