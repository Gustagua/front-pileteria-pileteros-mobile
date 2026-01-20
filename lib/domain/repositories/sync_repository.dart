import '../entities/entities.dart';

/// Resultado de sincronización.
class SyncResult {
  final bool success;
  final int itemsSynced;
  final int itemsFailed;
  final String? errorMessage;
  final Duration duration;

  const SyncResult({
    required this.success,
    this.itemsSynced = 0,
    this.itemsFailed = 0,
    this.errorMessage,
    required this.duration,
  });
}

/// Estado general de sincronización.
class SyncState {
  final bool isSyncing;
  final bool isOnline;
  final DateTime? lastFullSync;
  final List<CatalogSyncInfo> catalogStates;
  final int pendingUploads;

  const SyncState({
    this.isSyncing = false,
    this.isOnline = false,
    this.lastFullSync,
    this.catalogStates = const [],
    this.pendingUploads = 0,
  });

  bool get hasErrors => catalogStates.any((c) => c.hasError);
  bool get needsSync => catalogStates.any((c) => c.needsSync);
}

/// Repositorio de sincronización general.
abstract interface class SyncRepository {
  /// Inicia sincronización completa.
  Future<SyncResult> syncAll();

  /// Sincroniza solo catálogos.
  Future<SyncResult> syncCatalogs();

  /// Procesa la cola de envío.
  Future<SyncResult> processQueue();

  /// Obtiene el estado actual de sincronización.
  Future<SyncState> getState();

  /// Verifica conectividad.
  Future<bool> checkConnectivity();

  /// Programa sincronización en background.
  Future<void> scheduleBackgroundSync();

  /// Cancela sincronización en background.
  Future<void> cancelBackgroundSync();

  /// Stream del estado de sincronización.
  Stream<SyncState> get stateChanges;

  /// Stream de resultados de sincronización.
  Stream<SyncResult> get syncResults;
}
