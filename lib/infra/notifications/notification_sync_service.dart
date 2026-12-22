// lib/infra/notifications/notification_sync_service.dart
//
// Servicio de sincronización de notificaciones in-app.
// Funciona de forma independiente al worker de reportes.

import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/datasources/impl/notification_remote_datasource_impl.dart';
import '../../domain/entities/entities.dart';

/// Servicio de sincronización de notificaciones in-app.
///
/// Este servicio maneja:
/// - Polling periódico cuando la app está activa
/// - Suscripción realtime a nuevas notificaciones
/// - Caché local del conteo de no leídas
///
/// Es independiente de la subida de reportes (la hace el motor de sincronización).
/// La sincronización realtime es la principal fuente de actualizaciones.
class NotificationSyncService {
  NotificationSyncService({
    required LoggerPort logger,
    SupabaseClient? supabaseClient,
    Duration pollInterval = const Duration(minutes: 5),
  })  : _logger = logger,
        _supabaseClient = supabaseClient,
        _pollInterval = pollInterval;

  final LoggerPort _logger;
  final SupabaseClient? _supabaseClient;
  final Duration _pollInterval;

  NotificationRemoteDataSourceImpl? _dataSource;
  NotificationRemoteDataSourceImpl get _ds =>
      _dataSource ??= NotificationRemoteDataSourceImpl(
        supabaseClient: _supabaseClient,
        logger: _logger,
      );

  // State
  bool _isInitialized = false;
  Timer? _pollTimer;
  StreamSubscription<AppNotification>? _realtimeSubscription;

  // Controllers
  final _unreadCountController = StreamController<int>.broadcast();
  final _newNotificationController = StreamController<AppNotification>.broadcast();

  int _cachedUnreadCount = 0;
  String? _currentUserId;

  // ══════════════════════════════════════════════════════════════════════════
  // PUBLIC API
  // ══════════════════════════════════════════════════════════════════════════

  /// Stream del conteo de notificaciones no leídas.
  Stream<int> get unreadCountStream => _unreadCountController.stream;

  /// Stream de nuevas notificaciones (para mostrar toast/badge).
  Stream<AppNotification> get newNotificationStream =>
      _newNotificationController.stream;

  /// Conteo actual de no leídas (cache).
  int get unreadCount => _cachedUnreadCount;

  /// Indica si el servicio está activo.
  bool get isActive => _isInitialized && _currentUserId != null;

  /// Inicializa el servicio para un usuario.
  ///
  /// Debe llamarse después del login exitoso.
  Future<void> initialize(String userId) async {
    if (_isInitialized && _currentUserId == userId) return;

    _logger.debug('NotificationSync: initializing', ctx: {'userId': userId});

    // Limpiar suscripción anterior si hay cambio de usuario
    if (_currentUserId != null && _currentUserId != userId) {
      await _cleanup();
    }

    _currentUserId = userId;
    _isInitialized = true;

    // 1. Fetch inicial del conteo
    await _refreshUnreadCount();

    // 2. Iniciar suscripción realtime
    _startRealtimeSubscription();

    // 3. Iniciar polling como backup (realtime puede fallar)
    _startPolling();

    _logger.info('NotificationSync: initialized', ctx: {
      'userId': userId,
      'unreadCount': _cachedUnreadCount,
    });
  }

  /// Refresca manualmente el conteo de no leídas.
  ///
  /// Útil cuando se vuelve del background o se abre la app.
  Future<void> refresh() async {
    if (!_isInitialized || _currentUserId == null) return;
    await _refreshUnreadCount();
  }

  /// Decrementa el conteo local (optimistic update al marcar como leída).
  void decrementUnreadCount([int by = 1]) {
    _cachedUnreadCount = (_cachedUnreadCount - by).clamp(0, 999);
    _unreadCountController.add(_cachedUnreadCount);
  }

  /// Incrementa el conteo local (rollback de optimistic update).
  void incrementUnreadCount([int by = 1]) {
    _cachedUnreadCount = _cachedUnreadCount + by;
    _unreadCountController.add(_cachedUnreadCount);
  }

  /// Marca todas como leídas (optimistic update).
  void markAllAsReadLocally() {
    _cachedUnreadCount = 0;
    _unreadCountController.add(0);
  }

  /// Pausa el servicio (app va a background).
  void pause() {
    _logger.debug('NotificationSync: pausing');
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// Resume el servicio (app vuelve a foreground).
  Future<void> resume() async {
    _logger.debug('NotificationSync: resuming');
    if (!_isInitialized) return;

    // Refrescar y reiniciar polling
    await _refreshUnreadCount();
    _startPolling();
  }

  /// Detiene el servicio completamente.
  Future<void> dispose() async {
    _logger.debug('NotificationSync: disposing');
    await _cleanup();
    await _unreadCountController.close();
    await _newNotificationController.close();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // INTERNAL
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _refreshUnreadCount() async {
    if (_currentUserId == null) return;

    try {
      final count = await _ds.fetchUnreadCount(_currentUserId!);
      _cachedUnreadCount = count;
      _unreadCountController.add(count);
    } catch (e) {
      _logger.warn('NotificationSync: error fetching count', ctx: {
        'error': e.toString(),
      });
    }
  }

  void _startRealtimeSubscription() {
    if (_currentUserId == null) return;

    _realtimeSubscription?.cancel();

    final stream = _ds.subscribeToNotifications(_currentUserId!);
    _realtimeSubscription = stream.listen(
      (notification) {
        _logger.debug('NotificationSync: new notification via realtime', ctx: {
          'id': notification.id,
          'title': notification.title,
        });

        // Incrementar conteo
        _cachedUnreadCount++;
        _unreadCountController.add(_cachedUnreadCount);

        // Emitir para UI (toast, badge animation)
        _newNotificationController.add(notification);
      },
      onError: (e) {
        _logger.warn('NotificationSync: realtime error', ctx: {
          'error': e.toString(),
        });
        // Realtime falló, polling es el backup
      },
    );
  }

  void _startPolling() {
    _pollTimer?.cancel();

    _pollTimer = Timer.periodic(_pollInterval, (_) async {
      await _refreshUnreadCount();
    });
  }

  Future<void> _cleanup() async {
    _pollTimer?.cancel();
    _pollTimer = null;

    await _realtimeSubscription?.cancel();
    _realtimeSubscription = null;

    await _ds.unsubscribe();

    _cachedUnreadCount = 0;
    _currentUserId = null;
    _isInitialized = false;
  }
}
