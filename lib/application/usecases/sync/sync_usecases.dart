// application/usecases/sync/sync_usecases.dart
//
// Use cases de sincronización.
// NOTA: El procesamiento de cola se maneja por WorkManager (BackgroundSyncService),
// no por use cases. Estos use cases son para consultas y acciones del usuario.

import '../../../domain/core/result.dart';
import '../../../domain/repositories/queue_repository.dart';
import '../../../domain/repositories/catalog_repository.dart';
import '../../../infra/sync/immediate_sync_scheduler.dart';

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

/// Use case para sincronización de catálogos y disparar cola.
class FullSyncUseCase {
  FullSyncUseCase(this._catalogRepository, this._backgroundSyncService);

  final CatalogRepository _catalogRepository;
  final ImmediateSyncScheduler _backgroundSyncService;

  /// Ejecuta sincronización completa.
  ///
  /// 1. Sincroniza catálogos (delta sync)
  /// 2. Agenda procesamiento de cola vía WorkManager
  Future<Result<SyncResult, Failure>> call() async {
    // Sincronizar catálogos
    final catalogResult = await _catalogRepository.syncAll();
    final catalogError = catalogResult.isFailure ? catalogResult.error : null;

    // Agendar procesamiento de cola (no bloqueante)
    // WorkManager lo procesará (funciona con app cerrada también)
    await _backgroundSyncService.scheduleImmediateSync();

    return Result.success(SyncResult(
      catalogSynced: catalogError == null,
      queueScheduled: true,
      hasErrors: catalogError != null,
    ));
  }
}

/// Resultado de sincronización completa.
class SyncResult {
  const SyncResult({
    required this.catalogSynced,
    required this.queueScheduled,
    required this.hasErrors,
  });

  final bool catalogSynced;
  final bool queueScheduled;
  final bool hasErrors;
}
