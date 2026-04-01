// lib/infra/sync/queue/processors/stock_usage_processor.dart
//
// Processor para la cola de uso de stock.

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../storage/hive_config.dart';
import '../base_queue_processor.dart';
import '../models/stock_usage_queue_item.dart';
import '../process_result.dart';
import '../queue_status.dart';

/// Processor para sincronización de uso de stock.
///
/// Prioridad: 3 (después de visitas, antes de notificaciones).
class StockUsageProcessor extends BaseQueueProcessor<StockUsageQueueItem> {
  StockUsageProcessor({
    required SupabaseClient supabase,
    required super.logger,
  })  : _supabase = supabase,
        super(
          id: 'stock_usage',
          priority: 3,
          boxName: HiveBoxes.stockUsageQueue,
          hiveTypeId: 61,
          // Usa QueueRetryPolicy.standard por defecto
        );

  final SupabaseClient _supabase;

  @override
  List<StockUsageQueueItem> getPendingItems(Box<StockUsageQueueItem> box) {
    final items = <StockUsageQueueItem>[];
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
  Future<ProcessResult> processItem(StockUsageQueueItem item) async {
    try {
      // Marcar como procesando
      await updateItemStatus(item, QueueStatus.processing);

      // Enviar a Supabase (via RPC para actualizar inventario)
      await _supabase.schema('stock').rpc(
        'registrar_uso_item',
        params: {
          'p_piletero_id': item.pileteroId,
          'p_cuenta_id': item.cuentaId,
          'p_item_id': item.itemId,
          'p_cantidad': item.cantidad,
          'p_timestamp': item.timestamp.toIso8601String(),
          'p_reporte_local_id': item.reporteLocalId,
          'p_visita_id': item.visitaId,
          'p_observacion': item.observacion,
          'p_client_local_id': item.clientLocalId,
        },
      );

      // Éxito: eliminar de la cola
      await markCompleted(item);
      return const ProcessSuccess();
    } catch (e) {
      // Usar política centralizada de retry
      return handleException(item, e);
    }
  }

  @override
  Future<void> updateItemStatus(
    StockUsageQueueItem item,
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
    await box?.put(item.clientLocalId, updated);
  }
}
