import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:gustagua_core/gustagua_core.dart' show ConsoleLogger;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/services/push_token_unregistrar.dart';
import 'notification_service.dart';
import 'visit_notification_service.dart';

/// Handler para mensajes en background (debe ser top-level function).
/// 
/// Esta función se ejecuta cuando la app está en background o terminada.
/// Debe ser una función de nivel superior (no un método de clase).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Asegurar que Firebase esté inicializado
  await Firebase.initializeApp();

  // Log del mensaje recibido
  // ignore: avoid_print
  print('[FCM Background] Message: ${message.notification?.title ?? message.data['title']}');

  // Mensajes data-only de visitas: mostrar como notificación actualizable
  if (message.data['category'] == 'visitas' && message.data.containsKey('visita_id')) {
    await VisitNotificationService.initialize();
    final data = VisitNotificationService.fromFcmData(message.data);
    await VisitNotificationService.showOrUpdate(data);
    return;
  }

  // Mostrar notificación local si viene con datos pero sin notification payload
  if (message.notification == null && message.data.isNotEmpty) {
    await _showLocalNotification(message);
  }
}

/// Muestra una notificación local desde un mensaje FCM data-only.
Future<void> _showLocalNotification(RemoteMessage message) async {
  final plugin = FlutterLocalNotificationsPlugin();
  
  const androidDetails = AndroidNotificationDetails(
    'gpg_push_channel',
    'Push Notifications',
    channelDescription: 'Notificaciones push de Gustagua',
    importance: Importance.high,
    priority: Priority.high,
  );
  
  const iosDetails = DarwinNotificationDetails(
    presentAlert: true,
    presentBadge: true,
    presentSound: true,
  );
  
  const details = NotificationDetails(
    android: androidDetails,
    iOS: iosDetails,
  );
  
  await plugin.show(
    message.hashCode,
    message.data['title'] ?? 'Gustagua',
    message.data['body'] ?? '',
    details,
    payload: message.data['action_url'],
  );
}

/// Pide el permiso de notificaciones de FCM al iniciar, solo donde no hay una
/// explicación propia: en Android devuelve null sin llamar a [request] (el
/// permiso lo pide la app una sola vez y con explicación); en iOS lo pide y
/// devuelve su estado.
@visibleForTesting
Future<AuthorizationStatus?> requestPushPermissionAtInit({
  required bool isAndroid,
  required Future<AuthorizationStatus> Function() request,
}) async {
  if (isAndroid) return null;
  return request();
}

/// Servicio de Push Notifications usando Firebase Cloud Messaging.
/// 
/// Responsabilidades:
/// - Inicializar Firebase
/// - Obtener y refrescar el token FCM
/// - Manejar mensajes en foreground
/// - Sincronizar token con Supabase
/// - Crear canal de notificaciones en Android
class PushNotificationService implements PushTokenUnregistrar {
  PushNotificationService._();
  
  static final PushNotificationService instance = PushNotificationService._();
  
  final _logger = ConsoleLogger(tag: 'PushNotifications');
  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  
  bool _isInitialized = false;
  String? _currentToken;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  
  /// Callback para cuando se toca una notificación.
  void Function(String? actionUrl)? onNotificationTapped;
  
  /// Token FCM actual.
  String? get currentToken => _currentToken;
  
  /// Inicializa el servicio de push notifications.
  /// 
  /// Debe llamarse después de [Firebase.initializeApp].
  Future<void> initialize() async {
    if (_isInitialized) return;
    
    try {
      // 1. Crear canal de notificaciones en Android
      if (Platform.isAndroid) {
        await _createAndroidChannel();
      }
      
      // 2. Registrar handler de background
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      
      // 3. Permiso de notificaciones. En Android lo pide la app una sola vez,
      // después del login y con una explicación (main.dart): acá no se abre
      // el diálogo del sistema. El token FCM no depende del permiso.
      final status = await requestPushPermissionAtInit(
        isAndroid: Platform.isAndroid,
        request: () async => (await _messaging.requestPermission(
          alert: true,
          announcement: false,
          badge: true,
          carPlay: false,
          criticalAlert: false,
          provisional: false,
          sound: true,
        )).authorizationStatus,
      );

      _logger.info('Notification permission status', ctx: {
        'status': status?.name ?? 'not_requested_at_init',
      });

      if (status == AuthorizationStatus.denied) {
        _logger.warn('Notification permissions denied');
        return;
      }

      // 4. Obtener token FCM
      _currentToken = await _messaging.getToken();
      _logger.info('FCM token obtained', ctx: {
        'token': _currentToken?.substring(0, 20) ?? 'null',
      });
      
      // 5. Escuchar cambios de token
      _tokenSubscription = _messaging.onTokenRefresh.listen(_handleTokenRefresh);
      
      // 6. Manejar mensajes en foreground
      _foregroundSubscription = FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
      
      // 7. Manejar tap en notificación cuando app estaba cerrada
      final initialMessage = await _messaging.getInitialMessage();
      if (initialMessage != null) {
        _handleNotificationTap(initialMessage);
      }
      
      // 8. Manejar tap en notificación cuando app estaba en background
      FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);
      
      _isInitialized = true;
      _logger.info('Push notifications initialized');
      
    } catch (e, stack) {
      _logger.error('Failed to initialize push notifications', ctx: {
        'error': e.toString(),
        'stack': stack.toString(),
      });
    }
  }
  
  /// Crea el canal de notificaciones en Android.
  Future<void> _createAndroidChannel() async {
    const channel = AndroidNotificationChannel(
      'gpg_push_channel',
      'Push Notifications',
      description: 'Notificaciones push de Gustagua',
      importance: Importance.high,
    );

    // Canal adicional para visitas de supervisores
    const visitChannel = AndroidNotificationChannel(
      'gpg_supervisor_visits',
      'Visitas de Pileteros',
      description: 'Entrada y salida de pileteros en hoteles',
      importance: Importance.high,
    );

    final plugin = FlutterLocalNotificationsPlugin();
    final androidImpl = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.createNotificationChannel(channel);
    await androidImpl?.createNotificationChannel(visitChannel);
  }
  
  /// Maneja el refresh del token FCM.
  void _handleTokenRefresh(String newToken) {
    _logger.info('FCM token refreshed', ctx: {
      'token': newToken.substring(0, 20),
    });
    _currentToken = newToken;
    
    // Sincronizar con servidor
    syncTokenWithServer();
  }
  
  /// Maneja mensajes recibidos en foreground.
  void _handleForegroundMessage(RemoteMessage message) {
    _logger.debug('Foreground message received', ctx: {
      'title': message.notification?.title ?? message.data['title'],
      'data': message.data,
    });

    // Mensajes data-only de visitas: mostrar como notificación actualizable
    if (message.data['category'] == 'visitas' && message.data.containsKey('visita_id')) {
      _handleVisitNotification(message.data);
      return;
    }

    // Mostrar notificación local estándar
    _showForegroundNotification(message);
  }

  /// Maneja un mensaje de visita (data-only) mostrando notificación actualizable.
  Future<void> _handleVisitNotification(Map<String, dynamic> data) async {
    await VisitNotificationService.initialize();
    final visitData = VisitNotificationService.fromFcmData(data);
    await VisitNotificationService.showOrUpdate(visitData);
  }
  
  /// Muestra una notificación local para un mensaje en foreground.
  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;
    
    // Usar el servicio de notificaciones locales existente
    await NotificationService.instance.initialize();
    
    final plugin = FlutterLocalNotificationsPlugin();
    
    const androidDetails = AndroidNotificationDetails(
      'gpg_push_channel',
      'Push Notifications',
      channelDescription: 'Notificaciones push de Gustagua',
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
    );
    
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );
    
    const details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    
    await plugin.show(
      message.hashCode,
      notification.title ?? 'Gustagua',
      notification.body ?? '',
      details,
      payload: message.data['action_url'],
    );
  }
  
  /// Maneja el tap en una notificación.
  void _handleNotificationTap(RemoteMessage message) {
    _logger.debug('Notification tapped', ctx: {
      'title': message.notification?.title,
      'data': message.data,
    });
    
    final actionUrl = message.data['action_url'] as String?;
    onNotificationTapped?.call(actionUrl);
  }
  
  /// Sincroniza el token FCM con el servidor.
  /// 
  /// Llama a la función RPC `register_push_token()` que maneja la lógica
  /// de multi-dispositivo (máx 5 tokens por usuario).
  Future<bool> syncTokenWithServer() async {
    if (_currentToken == null) {
      _logger.warn('No FCM token to sync');
      return false;
    }
    
    try {
      final supabase = Supabase.instance.client;
      final userId = supabase.auth.currentUser?.id;
      
      if (userId == null) {
        _logger.warn('No authenticated user to sync token');
        return false;
      }
      
      // Llamar a la función RPC pública que usa auth.uid() internamente
      await supabase.rpc(
        'register_push_token',
        params: {
          'p_token': _currentToken,
          'p_device_info': {
            'platform': Platform.operatingSystem,
            'registered_at': DateTime.now().toIso8601String(),
          },
        },
      );
      
      _logger.info('FCM token registered with server', ctx: {
        'user_id': userId,
        'token': _currentToken?.substring(0, 20),
      });
      
      return true;
      
    } catch (e) {
      _logger.error('Failed to sync FCM token', ctx: {
        'error': e.toString(),
      });
      return false;
    }
  }
  
  /// Da de baja el token de este teléfono en el servidor.
  ///
  /// Llama a `public.unregister_push_token` (la baja que ya existe en el
  /// servidor: saca el token de la lista de dispositivos y del principal).
  /// **Tiene que correr con la sesión viva**, antes de cerrarla: sin sesión el
  /// servidor no sabe de quién es el token (SYNC-27, D-13).
  ///
  /// Devuelve `true` si el servidor confirmó la baja o si no había nada que
  /// dar de baja (este teléfono no tiene token). Nunca lanza.
  @override
  Future<bool> unregister() async {
    final token = _currentToken;
    if (token == null) return true;

    try {
      await Supabase.instance.client
          .rpc('unregister_push_token', params: {'p_token': token})
          .timeout(const Duration(seconds: 10));
      _logger.info('FCM token unregistered from server');
      return true;
    } catch (e) {
      _logger.error('Failed to unregister FCM token', ctx: {
        'error': e.toString(),
      });
      return false;
    }
  }

  /// Suscribe al usuario a un topic de FCM.
  Future<void> subscribeToTopic(String topic) async {
    try {
      await _messaging.subscribeToTopic(topic);
      _logger.debug('Subscribed to topic', ctx: {'topic': topic});
    } catch (e) {
      _logger.error('Failed to subscribe to topic', ctx: {
        'topic': topic,
        'error': e.toString(),
      });
    }
  }
  
  /// Desuscribe al usuario de un topic de FCM.
  Future<void> unsubscribeFromTopic(String topic) async {
    try {
      await _messaging.unsubscribeFromTopic(topic);
      _logger.debug('Unsubscribed from topic', ctx: {'topic': topic});
    } catch (e) {
      _logger.error('Failed to unsubscribe from topic', ctx: {
        'topic': topic,
        'error': e.toString(),
      });
    }
  }
  
  /// Libera recursos.
  void dispose() {
    _tokenSubscription?.cancel();
    _foregroundSubscription?.cancel();
    _isInitialized = false;
  }
}
