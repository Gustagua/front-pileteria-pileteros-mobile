// lib/infra/sync/queue/processors/visita_processor.dart
//
// Processor para la cola de visitas (entradas/salidas).

import 'dart:io';

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../storage/hive_config.dart';
import '../base_queue_processor.dart';
import '../models/visita_queue_item.dart';
import '../process_result.dart';
import '../queue_status.dart';

/// Processor para sincronización de visitas.
///
/// Prioridad: 2 (después de reportes, antes de stock).
class VisitaProcessor extends BaseQueueProcessor<VisitaQueueItem> {
  VisitaProcessor({
    required SupabaseClient supabase,
    required super.logger,
  })  : _supabase = supabase,
        super(
          id: 'visita',
          priority: 2,
          boxName: HiveBoxes.visitaQueue,
          hiveTypeId: 60,
          maxRetries: 5,
          baseBackoffSeconds: 30,
        );

  final SupabaseClient _supabase;

  @override
  List<VisitaQueueItem> getPendingItems(Box<VisitaQueueItem> box) {
    final items = <VisitaQueueItem>[];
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
  Future<ProcessResult> processItem(VisitaQueueItem item) async {
    try {
      // Marcar como procesando
      await updateItemStatus(item, QueueStatus.processing);

      // Enviar a Supabase
      await _supabase.schema('pileteria').from('visitas').insert(
            item.toSupabaseMap(),
          );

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
    VisitaQueueItem item,
    PostgrestException e,
  ) async {
    final code = e.code ?? '';

    // Duplicado = éxito (idempotencia)
    if (code == '23505' || e.message.contains('duplicate')) {
      await markCompleted(item);
      return const ProcessSuccess(alreadyExisted: true);
    }

    // Errores permanentes
    if (['400', '404', '422', '23503'].contains(code)) {
      // 23503 = FK violation (cuenta o piletero no existe)
      return await handlePermanentError(
          item, 'Error de datos: ${e.message}');
    }

    // Otros = transitorios (500, timeout, etc.)
    return await handleTransientError(item, e.message);
  }

  @override
  Future<void> updateItemStatus(
    VisitaQueueItem item,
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
