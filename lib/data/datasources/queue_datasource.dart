import '../../domain/repositories/queue_repository.dart'
    show QueueItem, QueueItemStatus;

/// DataSource local para la cola de upload (Hive).
abstract interface class QueueLocalDataSource {
  /// Guarda un item en la cola.
  Future<void> saveQueueItem(QueueItem item);

  /// Obtiene un item por ID.
  Future<QueueItem?> getQueueItemById(String id);

  /// Obtiene item por ID de reporte.
  Future<QueueItem?> getQueueItemByReporte(String reporteId);

  /// Obtiene todos los items.
  Future<List<QueueItem>> getAllItems();

  /// Obtiene items por estado.
  Future<List<QueueItem>> getItemsByStatus(QueueItemStatus status);

  /// Obtiene el siguiente item pendiente (FIFO).
  Future<QueueItem?> getNextPending();

  /// Actualiza el estado de un item.
  Future<void> updateStatus(
    String id,
    QueueItemStatus status, {
    String? errorMessage,
  });

  /// Incrementa el contador de intentos.
  Future<void> incrementAttemptCount(String id);

  /// Elimina un item de la cola.
  Future<void> deleteQueueItem(String id);

  /// Elimina items completados.
  Future<int> deleteCompleted();

  /// Cuenta items por estado.
  Future<Map<QueueItemStatus, int>> countByStatus();

  /// Limpia toda la cola.
  Future<void> clearAll();
}
