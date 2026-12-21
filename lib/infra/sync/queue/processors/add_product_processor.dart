// lib/infra/sync/queue/processors/add_product_processor.dart
//
// Processor para la cola de añadir productos a reportes existentes.

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../storage/hive_config.dart';
import '../base_queue_processor.dart';
import '../models/add_product_queue_item.dart';
import '../process_result.dart';
import '../queue_status.dart';

/// Processor para sincronización de productos añadidos a reportes.
///
/// **RETIRADO (SYNC-25, mobile#33):** el worker ya no lo registra y nadie
/// escribe `add_product_queue_box`. Los productos salen por el motor nuevo. La
/// clase queda hasta que #44 retire la cola vieja entera.
///
/// Prioridad: 2 (alta, después de reportes/visitas).
/// Usa la función RPC `pileteria.add_product_to_report`.
class AddProductProcessor extends BaseQueueProcessor<AddProductQueueItem> {
  AddProductProcessor({
    required SupabaseClient supabase,
    required super.logger,
  })  : _supabase = supabase,
        super(
          id: 'add_product',
          priority: 2, // Alta prioridad
          boxName: HiveBoxes.addProductQueue,
          hiveTypeId: 69, // Debe coincidir con @HiveType(typeId: 69) en el modelo
          // Usa QueueRetryPolicy.standard por defecto
        );

  final SupabaseClient _supabase;

  @override
  List<AddProductQueueItem> getPendingItems(Box<AddProductQueueItem> box) {
    final items = <AddProductQueueItem>[];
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
  Future<ProcessResult> processItem(AddProductQueueItem item) async {
    try {
      // Marcar como procesando
      await updateItemStatus(item, QueueStatus.processing);

      // Llamar a la función RPC
      final response = await _supabase.schema('pileteria').rpc(
        'add_product_to_report',
        params: {
          'p_reporte_id': item.reporteId,
          'p_item_id': item.itemId,
          'p_cantidad_usada': item.cantidadUsada,
          'p_nombre_snapshot': item.nombreSnapshot,
          'p_marca_snapshot': item.marcaSnapshot,
          'p_added_at': item.addedAt.toIso8601String(),
          'p_client_local_id': item.clientLocalId,
        },
      );

      // Parsear respuesta
      final result = response as Map<String, dynamic>?;
      
      if (result == null) {
        throw Exception('Respuesta vacía del servidor');
      }

      final success = result['success'] as bool? ?? false;
      
      if (!success) {
        final error = result['error'] as String? ?? 'UNKNOWN';
        final message = result['message'] as String? ?? 'Error desconocido';
        
        // Errores que no deben reintentarse
        if (error == 'NOT_OWNER' || 
            error == 'EXPIRED' || 
            error == 'REPORT_NOT_FOUND' ||
            error == 'INVALID_ITEM') {
          // Marcar como fallido permanentemente
          await updateItemStatus(
            item, 
            QueueStatus.failed,
            error: '$error: $message',
          );
          return ProcessFailure(reason: '$error: $message');
        }
        
        // Otros errores pueden reintentarse
        throw Exception('$error: $message');
      }

      // Verificar si fue idempotente (info ya se loguea en BaseQueueProcessor)
      // final idempotent = result['idempotent'] as bool? ?? false;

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
    AddProductQueueItem item,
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
      processingStartedAt:
          status == QueueStatus.processing ? DateTime.now() : null,
    );
    await box?.put(item.clientLocalId, updated);
  }
}
