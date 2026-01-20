import '../core/result.dart';

/// Estado de un item en la cola de upload.
enum QueueItemStatus {
  /// Pendiente de envío
  pending,

  /// Enviándose actualmente
  uploading,

  /// Falló el envío (reintentará)
  failed,

  /// Enviado exitosamente
  completed,
}

/// Representa un item en la cola de upload.
class QueueItem {
  const QueueItem({
    required this.id,
    required this.reporteId,
    required this.status,
    required this.createdAt,
    this.lastAttemptAt,
    this.attemptCount = 0,
    this.errorMessage,
  });

  final String id;
  final String reporteId;
  final QueueItemStatus status;
  final DateTime createdAt;
  final DateTime? lastAttemptAt;
  final int attemptCount;
  final String? errorMessage;
}

/// Interfaz para gestión de la cola de upload.
///
/// Los reportes se encolan para upload y se procesan en background
/// con reintentos automáticos y backoff exponencial.
abstract interface class QueueRepository {
  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todos los items en cola.
  Future<Result<List<QueueItem>, Failure>> getQueueItems();

  /// Obtiene items pendientes de envío.
  Future<Result<List<QueueItem>, Failure>> getPendingItems();

  /// Obtiene el item en cola para un reporte específico.
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(String reporteId);

  /// Cuenta de items en cola por estado.
  Future<Result<Map<QueueItemStatus, int>, Failure>> getQueueStats();

  // ══════════════════════════════════════════════════════════════════════════
  // OPERACIONES
  // ══════════════════════════════════════════════════════════════════════════

  /// Agrega un reporte a la cola de upload.
  Future<Result<QueueItem, Failure>> enqueue(String reporteId);

  /// Procesa el siguiente item en cola.
  ///
  /// Retorna true si se procesó exitosamente, false si falló.
  Future<Result<bool, Failure>> processNext();

  /// Procesa todos los items pendientes.
  ///
  /// Retorna el número de items procesados exitosamente.
  Future<Result<int, Failure>> processAll();

  /// Reintenta un item específico que falló.
  Future<Result<void, Failure>> retry(String queueItemId);

  /// Cancela un item en cola (lo elimina sin enviar).
  Future<Result<void, Failure>> cancel(String queueItemId);

  /// Limpia items completados de la cola.
  Future<Result<int, Failure>> clearCompleted();

  // ══════════════════════════════════════════════════════════════════════════
  // EVENTOS
  // ══════════════════════════════════════════════════════════════════════════

  /// Stream de cambios en la cola.
  Stream<List<QueueItem>> watchQueue();

  /// Stream de items completados (para notificaciones).
  Stream<QueueItem> watchCompleted();
}
