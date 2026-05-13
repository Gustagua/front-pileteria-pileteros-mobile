// lib/infra/notifications/worker_notification_service.dart
//
// Servicio unificado de notificaciones para el sistema de colas.
// Resuelve el problema de notificaciones duplicadas entre worker e in-app.
//
// IMPORTANTE: Todos los sistemas (Worker, Banner, main.dart) deben usar
// este servicio para evitar notificaciones colgadas.

import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../logging/console_logger.dart';

/// IDs fijos para cada tipo de notificación.
/// Usar el mismo ID permite actualizar/cancelar correctamente.
class WorkerNotificationIds {
  const WorkerNotificationIds._();

  /// Notificación de progreso de cola (actualizable)
  static const int queueProgress = 100;

  /// Notificación de resultado final (success/error)
  static const int queueResult = 101;
}

/// Estados posibles de la cola para notificaciones.
enum QueueNotificationState {
  /// Esperando conexión para subir
  waitingConnection,

  /// Subiendo activamente
  uploading,

  /// Procesamiento completado exitosamente
  success,

  /// Hubo errores en algunos items
  partialError,

  /// Sin conexión después de timeout
  noConnection,

  /// Cola vacía, nada que mostrar
  empty,
}

/// Servicio unificado de notificaciones para el sistema de colas.
///
/// Características:
/// - IDs fijos para actualizar/cancelar correctamente
/// - Funciona desde worker (isolate) y app principal
/// - Un solo canal de notificaciones
/// - Progreso visual con barra y contador
///
/// Uso:
/// ```dart
/// await WorkerNotificationService.initialize();
/// await WorkerNotificationService.showProgress(
///   state: QueueNotificationState.uploading,
///   current: 2,
///   total: 5,
/// );
/// ```
class WorkerNotificationService {
  static FlutterLocalNotificationsPlugin? _plugin;
  static bool _initialized = false;
  static Future<void> Function()? _onRetrySync;
  static final _logger = ConsoleLogger(tag: 'WorkerNotifications');

  static const _channelId = 'gpg_queue_channel';
  static const _channelName = 'Cola de Sincronización';
  static const _channelDesc = 'Estado de subida de reportes y datos';
  static const _retrySyncPayload = 'retry_sync';

  /// Inicializa el servicio de notificaciones.
  /// Seguro llamar múltiples veces (idempotente).
  static Future<void> initialize() async {
    if (_initialized && _plugin != null) return;

    _plugin ??= FlutterLocalNotificationsPlugin();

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

  /// Registra el callback que se ejecuta cuando el usuario toca una
  /// notificación con payload de retry. Si la app fue lanzada desde una
  /// notificación de retry mientras estaba cerrada, ejecuta el callback
  /// inmediatamente (cold-start tap).
  ///
  /// Solo debe llamarse desde el isolate principal y después de
  /// [initialize].
  static Future<void> setRetryHandler(
    Future<void> Function() onRetrySync,
  ) async {
    _onRetrySync = onRetrySync;

    if (_plugin == null) return;

    final launchDetails = await _plugin!.getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp == true &&
        launchDetails?.notificationResponse?.payload == _retrySyncPayload) {
      _logger.info('App launched from retry notification — running handler');
      unawaited(_runRetrySync());
    }
  }

  static void _handleNotificationResponse(NotificationResponse response) {
    if (response.payload != _retrySyncPayload || _onRetrySync == null) return;
    unawaited(_runRetrySync());
  }

  static Future<void> _runRetrySync() async {
    final onRetrySync = _onRetrySync;
    if (onRetrySync == null) return;

    try {
      await onRetrySync();
    } catch (e, st) {
      _logger.warn(
        'Retry sync failed from notification tap',
        ctx: {'error': e.toString(), 'stack_trace': st.toString()},
      );
    }
  }

  /// Muestra notificación de progreso de cola.
  ///
  /// [state] - Estado actual de la cola
  /// [current] - Item actual procesándose (1-based)
  /// [total] - Total de items a procesar
  /// [pendingCount] - Items esperando en cola
  /// [failedCount] - Items que fallaron
  static Future<void> showProgress({
    required QueueNotificationState state,
    int current = 0,
    int total = 0,
    int pendingCount = 0,
    int failedCount = 0,
  }) async {
    if (!_initialized || _plugin == null) {
      await initialize();
    }

    // Si está vacío, cancelar
    if (state == QueueNotificationState.empty) {
      await cancelProgress();
      return;
    }

    final (title, body, ongoing, showProgress, importance) = switch (state) {
      QueueNotificationState.waitingConnection => (
          'Reportes pendientes',
          '${_pluralize(pendingCount > 0 ? pendingCount : total, 'reporte', 'reportes')} esperando conexión — Toca para reintentar',
          true,
          false,
          Importance.low,
        ),
      QueueNotificationState.uploading => (
          'Subiendo reportes',
          '$current de $total',
          true,
          true,
          Importance.low,
        ),
      QueueNotificationState.noConnection => (
          'Sin conexión',
          '${_pluralize(pendingCount > 0 ? pendingCount : total, 'reporte pendiente', 'reportes pendientes')} — Toca para reintentar',
          false,
          false,
          Importance.low,
        ),
      _ => ('', '', false, false, Importance.low),
    };

    // Estados finales se muestran con showResult, no aquí
    if (state == QueueNotificationState.success ||
        state == QueueNotificationState.partialError) {
      return;
    }

    final payload = (state == QueueNotificationState.waitingConnection ||
            state == QueueNotificationState.noConnection)
        ? _retrySyncPayload
        : null;

    await _showNotification(
      id: WorkerNotificationIds.queueProgress,
      title: title,
      body: body,
      ongoing: ongoing,
      importance: importance,
      showProgress: showProgress,
      progress: current,
      maxProgress: total,
      payload: payload,
    );
  }

  /// Muestra notificación de resultado final.
  ///
  /// [successCount] - Items subidos correctamente
  /// [failedCount] - Items que fallaron
  /// [errorMessage] - Mensaje de error opcional
  static Future<void> showResult({
    int successCount = 0,
    int failedCount = 0,
    String? errorMessage,
  }) async {
    if (!_initialized || _plugin == null) {
      await initialize();
    }

    // Primero cancelar la de progreso
    await cancelProgress();

    // Si no hay nada que reportar, no mostrar
    if (successCount == 0 && failedCount == 0) return;

    final String title;
    final String body;
    final Importance importance;

    if (failedCount > 0 && successCount > 0) {
      // Éxito parcial
      title = 'Reportes enviados con errores';
      body = '$successCount enviados, $failedCount fallaron';
      importance = Importance.high;
    } else if (failedCount > 0) {
      // Solo errores
      title = 'Error al subir reportes';
      body = errorMessage ?? _pluralize(failedCount, 'reporte falló', 'reportes fallaron');
      importance = Importance.high;
    } else {
      // Todo exitoso
      title = '¡Reportes enviados!';
      body = _pluralize(successCount, 'reporte subido', 'reportes subidos');
      importance = Importance.defaultImportance;
    }

    await _showNotification(
      id: WorkerNotificationIds.queueResult,
      title: title,
      body: body,
      ongoing: false,
      importance: importance,
      autoCancel: true,
    );
  }

  /// Cancela la notificación de progreso.
  /// Usar cuando la cola queda vacía o al volver a la app.
  static Future<void> cancelProgress() async {
    await _plugin?.cancel(WorkerNotificationIds.queueProgress);
  }

  /// Cancela la notificación de resultado.
  static Future<void> cancelResult() async {
    await _plugin?.cancel(WorkerNotificationIds.queueResult);
  }

  /// Cancela todas las notificaciones de cola.
  static Future<void> cancelAll() async {
    await _plugin?.cancel(WorkerNotificationIds.queueProgress);
    await _plugin?.cancel(WorkerNotificationIds.queueResult);
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // HELPERS PRIVADOS
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> _showNotification({
    required int id,
    required String title,
    required String body,
    required bool ongoing,
    Importance importance = Importance.low,
    bool showProgress = false,
    int progress = 0,
    int maxProgress = 100,
    bool autoCancel = false,
    String? payload,
  }) async {
    if (_plugin == null) return;

    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: importance,
      priority: importance == Importance.high ? Priority.high : Priority.low,
      ongoing: ongoing,
      autoCancel: autoCancel || !ongoing,
      showProgress: showProgress,
      maxProgress: maxProgress,
      progress: progress,
      onlyAlertOnce: true, // No vibrar/sonar en cada update
      icon: '@mipmap/ic_launcher',
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: importance != Importance.low,
      presentBadge: false,
      presentSound: importance == Importance.high,
    );

    await _plugin!.show(
      id,
      title,
      body,
      NotificationDetails(android: androidDetails, iOS: iosDetails),
      payload: payload,
    );
  }

  static String _pluralize(int count, String singular, String plural) {
    return count == 1 ? '1 $singular' : '$count $plural';
  }
}
