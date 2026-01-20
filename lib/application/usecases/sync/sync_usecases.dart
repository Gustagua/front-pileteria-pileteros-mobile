import '../../../domain/core/result.dart';
import '../../../domain/repositories/queue_repository.dart';
import '../../../domain/repositories/catalog_repository.dart';

/// Use case para procesar la cola de uploads.
class ProcessQueueUseCase {
  ProcessQueueUseCase(this._queueRepository);

  final QueueRepository _queueRepository;

  /// Procesa todos los items pendientes en la cola.
  Future<Result<int, Failure>> call() {
    return _queueRepository.processAll();
  }
}

/// Use case para procesar el siguiente item de la cola.
class ProcessNextQueueItemUseCase {
  ProcessNextQueueItemUseCase(this._queueRepository);

  final QueueRepository _queueRepository;

  /// Procesa el siguiente item pendiente.
  Future<Result<bool, Failure>> call() {
    return _queueRepository.processNext();
  }
}

/// Use case para obtener estadísticas de la cola.
class GetQueueStatsUseCase {
  GetQueueStatsUseCase(this._queueRepository);

  final QueueRepository _queueRepository;

  /// Obtiene estadísticas de items por estado.
  Future<Result<Map<QueueItemStatus, int>, Failure>> call() {
    return _queueRepository.getQueueStats();
  }
}

/// Use case para reintentar un item fallido.
class RetryQueueItemUseCase {
  RetryQueueItemUseCase(this._queueRepository);

  final QueueRepository _queueRepository;

  /// Reintenta enviar un item específico.
  Future<Result<void, Failure>> call(String queueItemId) {
    if (queueItemId.isEmpty) {
      return Future.value(
        const Result.failure(
            ValidationFailure(message: 'ID de item requerido')),
      );
    }
    return _queueRepository.retry(queueItemId);
  }
}

/// Use case para sincronización completa (catálogos + cola).
class FullSyncUseCase {
  FullSyncUseCase(this._catalogRepository, this._queueRepository);

  final CatalogRepository _catalogRepository;
  final QueueRepository _queueRepository;

  /// Ejecuta sincronización completa.
  ///
  /// 1. Sincroniza catálogos (delta sync)
  /// 2. Procesa cola de uploads
  Future<Result<SyncResult, Failure>> call() async {
    // Sincronizar catálogos
    final catalogResult = await _catalogRepository.syncAll();
    final catalogError = catalogResult.isFailure ? catalogResult.error : null;

    // Procesar cola
    final queueResult = await _queueRepository.processAll();
    final queueError = queueResult.isFailure ? queueResult.error : null;
    final uploadedCount = queueResult.isSuccess ? queueResult.value : 0;

    // Si ambos fallaron, retornar el primer error
    if (catalogError != null && queueError != null) {
      return Result.failure(catalogError);
    }

    return Result.success(SyncResult(
      catalogSynced: catalogError == null,
      uploadedCount: uploadedCount,
      hasErrors: catalogError != null || queueError != null,
    ));
  }
}

/// Resultado de sincronización completa.
class SyncResult {
  const SyncResult({
    required this.catalogSynced,
    required this.uploadedCount,
    required this.hasErrors,
  });

  final bool catalogSynced;
  final int uploadedCount;
  final bool hasErrors;
}
