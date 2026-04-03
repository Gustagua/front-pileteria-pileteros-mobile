// lib/infra/notifications/visit_notification_service.dart
//
// Servicio de notificaciones locales para visitas de pileteros.
// Muestra una notificación actualizable (ongoing) por cada visita activa.
//
// Permite que una sola notificación se actualice in-place a medida que:
// 1. El piletero ingresa → notificación ongoing con hora de entrada
// 2. Reporta piletas → se actualiza con cuadraditos de progreso
// 3. Sale → se actualiza con resumen final y se hace dismissible
//
// Sigue el patrón de WorkerNotificationService con IDs fijos y onlyAlertOnce.

import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Datos para mostrar/actualizar una notificación de visita.
class VisitNotificationData {
  const VisitNotificationData({
    required this.visitaId,
    required this.cuentaNombre,
    required this.pileteroNombre,
    required this.title,
    required this.body,
    required this.isActiva,
    this.actionUrl,
    this.isFirstShow = false,
  });

  final String visitaId;
  final String cuentaNombre;
  final String pileteroNombre;
  final String title;
  final String body;

  /// Si la visita está activa (ongoing no-dismissible) o finalizada (dismissible).
  final bool isActiva;

  /// URL para abrir al tocar la notificación.
  final String? actionUrl;

  /// true solo en la primera vez que se muestra (para que suene).
  final bool isFirstShow;

  /// ID de notificación derivado del visitaId (determinístico).
  int get notificationId => visitaId.hashCode & 0x7FFFFFFF;
}

/// Servicio de notificaciones locales para visitas de supervisores.
///
/// Usa IDs determinísticos por visita para actualizar la misma notificación.
/// Funciona desde el main isolate y desde el background handler de FCM.
class VisitNotificationService {
  static FlutterLocalNotificationsPlugin? _plugin;
  static bool _initialized = false;

  static const _channelId = 'gpg_supervisor_visits';
  static const _channelName = 'Visitas de Pileteros';
  static const _channelDesc = 'Entrada y salida de pileteros en hoteles';

  /// Inicializa el servicio. Idempotente.
  static Future<void> initialize() async {
    if (_initialized && _plugin != null) return;

    _plugin = FlutterLocalNotificationsPlugin();

    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _plugin!.initialize(
      const InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      ),
    );

    // Crear canal Android dedicado para visitas
    if (Platform.isAndroid) {
      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDesc,
        importance: Importance.high,
      );

      await _plugin!
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);
    }

    _initialized = true;
  }

  /// Muestra o actualiza la notificación de una visita.
  ///
  /// Usa el mismo [VisitNotificationData.notificationId] para que
  /// `plugin.show()` reemplace la notificación anterior.
  static Future<void> showOrUpdate(VisitNotificationData data) async {
    if (!_initialized || _plugin == null) {
      await initialize();
    }
    if (_plugin == null) return;

    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: data.isFirstShow ? Importance.high : Importance.low,
      priority: data.isFirstShow ? Priority.high : Priority.low,
      ongoing: data.isActiva,
      autoCancel: !data.isActiva,
      onlyAlertOnce: !data.isFirstShow,
      icon: '@mipmap/ic_launcher',
      styleInformation: BigTextStyleInformation(
        data.body,
        contentTitle: data.title,
      ),
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: data.isFirstShow,
      presentBadge: true,
      presentSound: data.isFirstShow,
    );

    await _plugin!.show(
      data.notificationId,
      data.title,
      data.body,
      NotificationDetails(android: androidDetails, iOS: iosDetails),
      payload: data.actionUrl,
    );
  }

  /// Cancela la notificación de una visita específica.
  static Future<void> cancel(String visitaId) async {
    final id = visitaId.hashCode & 0x7FFFFFFF;
    await _plugin?.cancel(id);
  }

  /// Construye [VisitNotificationData] desde un mensaje FCM data-only.
  ///
  /// Los campos vienen como strings en el mapa de data del push.
  static VisitNotificationData fromFcmData(Map<String, dynamic> data) {
    final tipo = data['tipo'] as String? ?? 'entrada';
    final visitaId = data['visita_id'] as String? ?? '';
    final cuentaNombre = data['cuenta_nombre'] as String? ?? 'Hotel';
    final pileteroNombre = data['piletero_nombre'] as String? ?? 'Piletero';
    final title = data['title'] as String? ?? '$cuentaNombre · $pileteroNombre';
    final body = data['body'] as String? ?? '';
    final actionUrl = data['action_url'] as String?;

    return VisitNotificationData(
      visitaId: visitaId,
      cuentaNombre: cuentaNombre,
      pileteroNombre: pileteroNombre,
      title: title,
      body: body,
      isActiva: tipo == 'entrada',
      actionUrl: actionUrl,
      isFirstShow: true,
    );
  }
}
