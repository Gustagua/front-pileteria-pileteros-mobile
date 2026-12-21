// lib/infra/sync/queue/processors/visita_processor.dart
//
// Processor para la cola de visitas (entradas/salidas).

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../storage/hive_config.dart';
import '../base_queue_processor.dart';
import '../models/visita_queue_item.dart';
import '../process_result.dart';
import '../queue_status.dart';

/// Processor para sincronización de visitas.
///
/// **RETIRADO (SYNC-24, mobile#34):** el worker ya no lo registra y nadie
/// escribe `visita_queue_box`. Las visitas salen por el motor nuevo. La clase
/// queda hasta que #44 retire la cola vieja entera.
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
          // Usa QueueRetryPolicy.standard por defecto
        );

  final SupabaseClient _supabase;

  /// Items en `processing` por más de este tiempo se consideran "stuck"
  /// (la app crasheó entre setStatus y el INSERT). Se rescatan a pending.
  static const _stuckProcessingThreshold = Duration(minutes: 5);

  @override
  List<VisitaQueueItem> getPendingItems(Box<VisitaQueueItem> box) {
    final items = <VisitaQueueItem>[];
    final now = DateTime.now();

    // Visitas cuya entrada sigue en la cola (en cualquier estado). Su salida
    // no se envía hasta que la entrada salga: el servidor rechaza una salida
    // sin entrada con una clave foránea que la app trata como definitiva.
    final entradasEnCola = <String>{
      for (final item in box.values)
        if (item.isEntrada) item.visitaId,
    };

    for (final key in box.keys) {
      final item = box.get(key);
      if (item == null) continue;

      // La salida espera a su entrada (no depende del reloj del teléfono).
      if (item.isSalida && entradasEnCola.contains(item.visitaId)) continue;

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
        continue;
      }

      // Items "stuck" en processing (crash entre setStatus(processing) e INSERT).
      // El UNIQUE constraint en (visita_id, tipo) garantiza idempotencia
      // si el INSERT ya había completado: la política de retry trata 23505
      // como éxito y limpia el item de la cola.
      if (item.status == QueueStatus.processing) {
        final processingStart = item.processingStartedAt;
        if (processingStart != null) {
          final age = now.difference(processingStart);
          if (age > _stuckProcessingThreshold) {
            items.add(item);
          }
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
      // Marcar como procesando y registrar timestamp de inicio
      await updateItemStatus(
        item,
        QueueStatus.processing,
        processingStartedAt: DateTime.now(),
      );

      // Enviar a Supabase. Si el INSERT ya se realizó en un intento previo,
      // el UNIQUE (visita_id, tipo) en BD lo rechazará con 23505 y la
      // política de retry lo tratará como éxito (idempotencia).
      await _supabase.schema('pileteria').from('ingresos').insert(
            item.toSupabaseMap(),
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
    VisitaQueueItem item,
    QueueStatus status, {
    String? error,
    int? attemptCount,
    DateTime? nextRetryAt,
    DateTime? processingStartedAt,
  }) async {
    final updated = item.copyWith(
      status: status,
      lastError: error,
      attemptCount: attemptCount ?? item.attemptCount,
      nextRetryAt: nextRetryAt,
      processingStartedAt: processingStartedAt,
    );
    await box?.put(item.clientLocalId, updated);
  }
}
