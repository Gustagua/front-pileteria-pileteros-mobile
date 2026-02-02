// lib/infra/sync/queue/processors/notification_processor.dart
//
// Processor para la cola de retry de notificaciones.

import 'dart:io';

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../storage/hive_config.dart';
import '../base_queue_processor.dart';
import '../models/notification_retry_item.dart';
import '../process_result.dart';
import '../queue_status.dart';

/// Processor para retry de acciones de notificación.
///
/// Prioridad: 10 (baja, no es crítico).
class NotificationProcessor extends BaseQueueProcessor<NotificationRetryItem> {
  NotificationProcessor({
    required SupabaseClient supabase,
    required super.logger,
  })  : _supabase = supabase,
        super(
          id: 'notification',
          priority: 10,
          boxName: HiveBoxes.notificationRetryQueue,
          hiveTypeId: 62,
          maxRetries: 3, // Menos reintentos, no es crítico
          baseBackoffSeconds: 60,
        );

  final SupabaseClient _supabase;

  @override
  List<NotificationRetryItem> getPendingItems(Box<NotificationRetryItem> box) {
    final items = <NotificationRetryItem>[];
    final now = DateTime.now();

    for (final key in box.keys) {
      final item = box.get(key);
      if (item == null) continue;

      // Items pendientes
      if (item.status == QueueStatus.pending) {
        items.add(item);
        continue;
      }

      // Items en retry que ya pueden reintentarse
      if (item.status == QueueStatus.retrying) {
        final nextRetry = item.nextRetryAt;
        if (nextRetry == null || nextRetry.isBefore(now)) {
          items.add(item);
        }
      }
    }

    // Ordenar por createdAt (FIFO)
    items.sort((a, b) => a.createdAt.compareTo(b.createdAt));

    return items;
  }

  @override
  Future<ProcessResult> processItem(NotificationRetryItem item) async {
    try {
      // Marcar como procesando
      await updateItemStatus(item, QueueStatus.processing);

      // Ejecutar acción según tipo
      switch (item.action) {
        case NotificationRetryAction.markAsRead:
          await _supabase.schema('notifications').from('notifications').update({
            'read_at': DateTime.now().toIso8601String(),
            'status': 'read',
          }).eq('id', item.notificationId).eq('recipient_id', item.userId);
          break;

        case NotificationRetryAction.delete:
          await _supabase
              .schema('notifications')
              .from('notifications')
              .delete()
              .eq('id', item.notificationId)
              .eq('recipient_id', item.userId);
          break;

        case NotificationRetryAction.markAllAsRead:
          await _supabase.schema('notifications').rpc(
            'mark_all_as_read',
            params: {'p_user_id': item.userId},
          );
          break;

        case NotificationRetryAction.deleteAll:
          await _supabase.schema('notifications').rpc(
            'delete_all_notifications',
            params: {'p_user_id': item.userId},
          );
          break;

        case NotificationRetryAction.deleteRead:
          await _supabase.schema('notifications').rpc(
            'delete_read_notifications',
            params: {'p_user_id': item.userId},
          );
          break;
      }

      // Éxito: eliminar de la cola
      await markCompleted(item);
      return const ProcessSuccess();
    } on PostgrestException catch (e) {
      return await _handlePostgrestError(item, e);
    } on SocketException catch (e) {
      return await handleTransientError(item, 'Sin conexión: $e');
    } catch (e) {
      return await handleTransientError(item, e.toString());
    }
  }

  Future<ProcessResult> _handlePostgrestError(
    NotificationRetryItem item,
    PostgrestException e,
  ) async {
    final code = e.code ?? '';

    // 404 = notificación ya no existe, considerar éxito
    if (code == '404' || e.message.contains('not found')) {
      await markCompleted(item);
      return const ProcessSuccess(alreadyExisted: true);
    }

    // Errores permanentes
    if (['400', '422'].contains(code)) {
      return await handlePermanentError(item, 'Error: ${e.message}');
    }

    // Otros = transitorios
    return await handleTransientError(item, e.message);
  }

  @override
  Future<void> updateItemStatus(
    NotificationRetryItem item,
    QueueStatus status, {
    String? error,
    int? attemptCount,
    DateTime? nextRetryAt,
  }) async {
    final updated = item.copyWith(
      status: status,
      lastError: error,
      attemptCount: attemptCount ?? item.attemptCount,
      nextRetryAt: nextRetryAt,
    );
    await box?.put(item.key, updated);
  }
}
