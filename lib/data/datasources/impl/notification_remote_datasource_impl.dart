import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/entities/entities.dart';
import '../notification_datasource.dart';

/// Implementación de NotificationRemoteDataSource usando Supabase.
///
/// Maneja notificaciones in-app via schema `notifications`.
class NotificationRemoteDataSourceImpl implements NotificationRemoteDataSource {
  NotificationRemoteDataSourceImpl({
    SupabaseClient? supabaseClient,
    LoggerPort? logger,
  })  : _explicitClient = supabaseClient,
        _logger = logger ?? const NullLogger();

  final SupabaseClient? _explicitClient;
  final LoggerPort _logger;
  
  SupabaseClient get _supabase => _explicitClient ?? Supabase.instance.client;
  SupabaseQueryBuilder _notifications(String table) => 
      _supabase.schema('notifications').from(table);

  RealtimeChannel? _channel;
  StreamController<AppNotification>? _notificationController;

  // ══════════════════════════════════════════════════════════════════════════
  // QUERIES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<AppNotification>> fetchUnreadNotifications({
    required String userId,
    int limit = 50,
  }) async {
    _logger.debug('fetchUnreadNotifications', ctx: {'userId': userId, 'limit': limit});

    try {
      final response = await _notifications('notifications')
          .select()
          .eq('recipient_id', userId)
          .neq('status', 'read')
          .order('priority', ascending: false)
          .order('created_at', ascending: false)
          .limit(limit);

      final notifications = (response as List)
          .map((json) => AppNotification.fromJson(json as Map<String, dynamic>))
          .toList();

      _logger.info('fetchUnreadNotifications: completado', ctx: {
        'count': notifications.length,
      });

      return notifications;
    } catch (e) {
      _logger.error('fetchUnreadNotifications: error', ctx: {'error': e.toString()});
      rethrow;
    }
  }

  @override
  Future<List<AppNotification>> fetchAllNotifications({
    required String userId,
    int limit = 50,
    int offset = 0,
  }) async {
    _logger.debug('fetchAllNotifications', ctx: {
      'userId': userId,
      'limit': limit,
      'offset': offset,
    });

    try {
      final response = await _notifications('notifications')
          .select()
          .eq('recipient_id', userId)
          .neq('category', 'visitas')
          .order('created_at', ascending: false)
          .range(offset, offset + limit - 1);

      final notifications = (response as List)
          .map((json) => AppNotification.fromJson(json as Map<String, dynamic>))
          .toList();

      _logger.info('fetchAllNotifications: completado', ctx: {
        'count': notifications.length,
      });

      return notifications;
    } catch (e) {
      _logger.error('fetchAllNotifications: error', ctx: {'error': e.toString()});
      rethrow;
    }
  }

  @override
  Future<int> fetchUnreadCount(String userId) async {
    _logger.debug('fetchUnreadCount', ctx: {'userId': userId});

    try {
      final response = await _notifications('notifications')
          .select()
          .eq('recipient_id', userId)
          .neq('status', 'read')
          .neq('category', 'visitas')
          .count(CountOption.exact);

      final count = response.count;

      _logger.debug('fetchUnreadCount: completado', ctx: {'count': count});

      return count;
    } catch (e) {
      _logger.error('fetchUnreadCount: error', ctx: {'error': e.toString()});
      rethrow;
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MUTATIONS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<bool> markAsRead({
    required int notificationId,
    required String userId,
  }) async {
    _logger.debug('markAsRead', ctx: {
      'notificationId': notificationId,
      'userId': userId,
    });

    try {
      // Usar la función RPC para marcar como leída
      await _supabase.schema('notifications').rpc(
        'mark_as_read',
        params: {
          'p_notification_id': notificationId,
          'p_user_id': userId,
        },
      );

      _logger.info('markAsRead: completado', ctx: {
        'notificationId': notificationId,
      });

      return true;
    } catch (e) {
      _logger.error('markAsRead: error', ctx: {'error': e.toString()});
      return false;
    }
  }

  @override
  Future<int> markAllAsRead(String userId) async {
    _logger.debug('markAllAsRead', ctx: {'userId': userId});

    try {
      // Actualizar todas las no leídas del usuario
      final response = await _notifications('notifications')
          .update({
            'status': 'read',
            'read_at': DateTime.now().toIso8601String(),
          })
          .eq('recipient_id', userId)
          .neq('status', 'read')
          .select();

      final count = (response as List).length;

      _logger.info('markAllAsRead: completado', ctx: {'count': count});

      return count;
    } catch (e) {
      _logger.error('markAllAsRead: error', ctx: {'error': e.toString()});
      rethrow;
    }
  }

  @override
  Future<bool> deleteNotification({
    required int notificationId,
    required String userId,
  }) async {
    _logger.debug('deleteNotification', ctx: {
      'notificationId': notificationId,
      'userId': userId,
    });

    try {
      await _notifications('notifications')
          .delete()
          .eq('id', notificationId)
          .eq('recipient_id', userId);

      _logger.info('deleteNotification: completado', ctx: {
        'notificationId': notificationId,
      });

      return true;
    } catch (e) {
      _logger.error('deleteNotification: error', ctx: {'error': e.toString()});
      return false;
    }
  }

  @override
  Future<int> deleteAllNotifications(String userId) async {
    _logger.debug('deleteAllNotifications', ctx: {'userId': userId});

    try {
      final response = await _supabase.schema('notifications').rpc(
        'delete_all_notifications',
        params: {'p_user_id': userId},
      );

      final count = (response as int?) ?? 0;
      _logger.info('deleteAllNotifications: completado', ctx: {'count': count});

      return count;
    } catch (e) {
      _logger.error('deleteAllNotifications: error', ctx: {'error': e.toString()});
      rethrow;
    }
  }

  @override
  Future<int> deleteReadNotifications(String userId) async {
    _logger.debug('deleteReadNotifications', ctx: {'userId': userId});

    try {
      final response = await _supabase.schema('notifications').rpc(
        'delete_read_notifications',
        params: {'p_user_id': userId},
      );

      final count = (response as int?) ?? 0;
      _logger.info('deleteReadNotifications: completado', ctx: {'count': count});

      return count;
    } catch (e) {
      _logger.error('deleteReadNotifications: error', ctx: {'error': e.toString()});
      rethrow;
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // REALTIME
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Stream<AppNotification> subscribeToNotifications(String userId) {
    _logger.debug('subscribeToNotifications', ctx: {'userId': userId});

    // Crear controller si no existe
    _notificationController ??= StreamController<AppNotification>.broadcast();

    // Cancelar canal anterior si existe
    _channel?.unsubscribe();

    // Crear nuevo canal con filtro por recipient_id
    _channel = _supabase
        .channel('notifications:$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'notifications',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_id',
            value: userId,
          ),
          callback: (payload) {
            _logger.debug('Realtime: nueva notificación', ctx: {
              'payload': payload.newRecord,
            });

            try {
              final notification = AppNotification.fromJson(
                payload.newRecord,
              );
              _notificationController?.add(notification);
            } catch (e) {
              _logger.error('Realtime: error parseando notificación', ctx: {
                'error': e.toString(),
              });
            }
          },
        )
        .subscribe((status, [error]) {
          _logger.debug('Realtime: status changed', ctx: {
            'status': status.name,
            'error': error?.toString(),
          });
        });

    return _notificationController!.stream;
  }

  @override
  Future<void> unsubscribe() async {
    _logger.debug('unsubscribe: cancelando suscripciones');

    await _channel?.unsubscribe();
    _channel = null;

    await _notificationController?.close();
    _notificationController = null;
  }
}
