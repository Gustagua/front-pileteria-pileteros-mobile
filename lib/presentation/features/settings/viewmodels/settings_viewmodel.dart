import 'package:flutter/foundation.dart';

import '../../../../domain/repositories/auth_repository.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/repositories/queue_repository.dart';
import '../../../../infra/sync/background_sync_service.dart';
import '../../../../infra/sync/sync_engine.dart';

/// ViewModel para la vista de configuración.
class SettingsViewModel extends ChangeNotifier {
  SettingsViewModel({
    required AuthRepository authRepository,
    required CatalogRepository catalogRepository,
    required QueueRepository queueRepository,
    required SyncEngine syncEngine,
    required BackgroundSyncService backgroundSyncService,
  })  : _authRepository = authRepository,
        _catalogRepository = catalogRepository,
        _queueRepository = queueRepository,
        _syncEngine = syncEngine,
        _backgroundSyncService = backgroundSyncService {
    _loadData();
  }

  final AuthRepository _authRepository;
  final CatalogRepository _catalogRepository;
  final QueueRepository _queueRepository;
  final SyncEngine _syncEngine;
  final BackgroundSyncService _backgroundSyncService;

  bool _disposed = false;

  AuthUser? _user;
  Map<QueueItemStatus, int> _queueStats = {};
  final Map<String, DateTime?> _catalogDates = {};
  bool _isLoading = true;
  bool _isSyncing = false;
  String? _syncError;

  /// Usuario actual.
  AuthUser? get user => _user;

  /// Estadísticas de la cola.
  Map<QueueItemStatus, int> get queueStats => _queueStats;

  /// Fechas de última sincronización por catálogo.
  Map<String, DateTime?> get catalogDates => _catalogDates;

  /// Si está cargando.
  bool get isLoading => _isLoading;

  /// Si está sincronizando.
  bool get isSyncing => _isSyncing;

  /// Mensaje del último intento de sync fallido (null si el último intento
  /// fue exitoso o aún no se intentó).
  String? get syncError => _syncError;

  /// Limpia el último error de sync (para banners/snackbars consumidos).
  void clearSyncError() {
    if (_syncError == null) return;
    _syncError = null;
    notifyListeners();
  }

  /// Reportes pendientes.
  int get pendingReports => _queueStats[QueueItemStatus.pending] ?? 0;

  /// Reportes fallidos.
  int get failedReports => _queueStats[QueueItemStatus.failed] ?? 0;

  Future<void> _loadData() async {
    _isLoading = true;
    notifyListeners();

    // Cargar usuario
    final userResult = await _authRepository.getCurrentUser();
    if (userResult.isSuccess) {
      _user = userResult.value;
    }

    // Cargar estadísticas de cola
    final statsResult = await _queueRepository.getQueueStats();
    if (statsResult.isSuccess) {
      _queueStats = statsResult.value;
    }

    // Cargar fechas de sincronización
    for (final catalog in ['piscinas', 'propiedades', 'tareas', 'items']) {
      _catalogDates[catalog] = await _catalogRepository.getLastSyncDate(catalog);
    }

    _isLoading = false;
    notifyListeners();
  }

  /// Refresca los datos recargando la cola desde disco.
  ///
  /// Útil después de que WorkManager procesó items en background:
  /// cierra y reabre el box de Hive para descartar la cache stale.
  ///
  /// Si el refresh falla (error de Hive), se conserva el estado actual
  /// y se reporta el error para mostrarlo en UI.
  Future<void> refresh() async {
    if (!_isSyncing) {
      final refreshResult = await _queueRepository.refreshFromDisk();
      refreshResult.when(
        success: (_) {},
        failure: (error) => _syncError = error.message,
      );
    }
    await _loadData();
  }

  /// Ejecuta sincronización completa: catálogos + cola de uploads.
  Future<void> syncAll() async {
    if (_isSyncing) return;

    _isSyncing = true;
    _syncError = null;
    notifyListeners();

    try {
      await _syncEngine.syncAll();
      await _backgroundSyncService.scheduleImmediateSync();
    } catch (e) {
      _syncError = e.toString();
    } finally {
      _isSyncing = false;
      await _loadData();
    }
  }

  /// Sincroniza solo catálogos.
  Future<void> syncCatalogs() async {
    if (_isSyncing) return;

    _isSyncing = true;
    notifyListeners();

    await _syncEngine.syncCatalogs();

    _isSyncing = false;
    await _loadData();
  }

  /// Agenda procesamiento de la cola de uploads vía WorkManager.
  /// El procesamiento ocurre en background, funciona con app cerrada.
  Future<void> processQueue() async {
    if (_isSyncing) return;

    _isSyncing = true;
    _syncError = null;
    notifyListeners();

    try {
      await _backgroundSyncService.scheduleImmediateSync();
    } catch (e) {
      _syncError = e.toString();
    } finally {
      _isSyncing = false;
      await _loadData();
    }
  }

  /// Fuerza resincronización completa de todos los catálogos.
  /// Útil cuando hay problemas con datos faltantes.
  Future<void> forceResync() async {
    if (_isSyncing) return;

    _isSyncing = true;
    notifyListeners();

    // Invalidar TODOS los catálogos para forzar fullSync.
    // Incluir catálogos de relación (propiedades_piscina, tareas_piscina, etc.)
    // que se sincronizan de forma independiente.
    for (final catalog in [
      'cuentas',
      'propiedades',
      'medicion_tipos',
      'propiedad_mediciones',
      'piscinas',
      'propiedades_piscina',
      'tareas',
      'tareas_piscina',
      'marcas',
      'unidades_medida',
      'items',
    ]) {
      await _catalogRepository.invalidateCatalog(catalog);
    }

    // Ejecutar sync completo
    await _syncEngine.syncCatalogs();

    _isSyncing = false;
    await _loadData();
  }

  /// Cierra sesión.
  Future<void> signOut() async {
    await _authRepository.signOut();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
