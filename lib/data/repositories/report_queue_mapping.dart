// lib/data/repositories/report_queue_mapping.dart
//
// Mapeo de la cola viva de reportes (`ReportQueueItem`, cola modular) al
// `QueueItem` de dominio. Vive aparte de `QueueRepositoryImpl` para poder
// usarlo y probarlo sin arrastrar `BackgroundSyncService` (workmanager).

import '../../domain/repositories/queue_repository.dart';
import '../../infra/sync/queue/models/report_queue_item.dart';
import '../../infra/sync/queue/queue_status.dart' as modular;

/// Convierte un ítem de la cola modular al modelo de dominio.
QueueItem mapReportQueueItemToDomain(ReportQueueItem item) {
  return QueueItem(
    id: item.clientLocalId,
    reporteId: item.reporteLocalId,
    payload: item.payload,
    status: mapQueueStatusToDomain(item.status),
    createdAt: item.createdAt,
    attemptCount: item.attemptCount,
    errorMessage: item.lastError,
  );
}

/// Estado de la cola modular -> estado de dominio.
///
/// `retrying` se muestra como `failed`: es un ítem con error que espera su
/// próximo intento.
QueueItemStatus mapQueueStatusToDomain(modular.QueueStatus status) {
  return switch (status) {
    modular.QueueStatus.pending => QueueItemStatus.pending,
    modular.QueueStatus.processing => QueueItemStatus.uploading,
    modular.QueueStatus.retrying => QueueItemStatus.failed,
    modular.QueueStatus.completed => QueueItemStatus.completed,
    modular.QueueStatus.failed => QueueItemStatus.failed,
  };
}
