import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthUser;

import '../../../../domain/repositories/auth_repository.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/repositories/image_upload_repository.dart';
import '../../../../domain/repositories/queue_repository.dart';
import '../../../../infra/logging/logger_port.dart';
import '../../../../infra/sync/background_sync_service.dart';
import '../../../../infra/sync/queue/processors/add_product_processor.dart';
import '../../../../infra/sync/queue/processors/notification_processor.dart';
import '../../../../infra/sync/queue/processors/report_processor.dart';
import '../../../../infra/sync/queue/processors/stock_usage_processor.dart';
import '../../../../infra/sync/queue/processors/visita_processor.dart';
import '../../../../infra/sync/queue/queue_orchestrator.dart';
import '../../../../infra/sync/sync_engine.dart';

/// ViewModel para la vista de configuración.
class SettingsViewModel extends ChangeNotifier {
  SettingsViewModel({
    required AuthRepository authRepository,
    required CatalogRepository catalogRepository,
    required QueueRepository queueRepository,
    required SyncEngine syncEngine,
    required BackgroundSyncService backgroundSyncService,
    required SupabaseClient supabase,
    required ImageUploadRepository imageUploadRepository,
    required LoggerPort logger,
  })  : _authRepository = authRepository,
        _catalogRepository = catalogRepository,
        _queueRepository = queueRepository,
        _syncEngine = syncEngine,
        _backgroundSyncService = backgroundSyncService,
        _supabase = supabase,
        _imageUploadRepository = imageUploadRepository,
        _logger = logger {
    _loadData();
    // Actualizar stats reactivamente cuando el worker modifica la cola.
    // Esto hace que la vista refleje el estado real sin necesidad de refrescar
    // manualmente después de que WorkManager procesa items.
    _queueSub = _queueRepository.watchQueue().listen((_) {
      if (!_disposed) _loadData();
    });
  }

  final AuthRepository _authRepository;
  final CatalogRepository _catalogRepository;
  final QueueRepository _queueRepository;
  final SyncEngine _syncEngine;
  final BackgroundSyncService _backgroundSyncService;
  final SupabaseClient _supabase;
  final ImageUploadRepository _imageUploadRepository;
  final LoggerPort _logger;

  bool _disposed = false;

  AuthUser? _user;
  Map<QueueItemStatus, int> _queueStats = {};
  final Map<String, DateTime?> _catalogDates = {};
  bool _isLoading = true;
  bool _isSyncing = false;
  String? _syncError;
  StreamSubscription<List<QueueItem>>? _queueSub;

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
  /// IMPORTANTE: `refreshFromDisk()` solo es seguro cuando NO hay una
  /// operación en curso en el main isolate. Los processors de `runQueueNow()`
  /// comparten la misma instancia de box (Hive cachea por nombre en el
  /// mismo isolate). Cerrar el box mientras un processor lo usa → HiveError.
  /// Si hay sync activo, se omite el reload y se leen los datos en memoria
  /// (que ya son frescos porque el main isolate los acaba de modificar).
  Future<void> refresh() async {
    if (!_isSyncing) {
      await _queueRepository.refreshFromDisk();
    }
    await _loadData();
  }

  /// Procesa todas las colas en el main isolate (in-process).
  ///
  /// A diferencia de [processQueue] (que agenda WorkManager en background),
  /// este método ejecuta el [QueueOrchestrator] directamente en el main
  /// isolate. Beneficios para debug:
  /// - Logs visibles en la consola de Flutter/VS Code.
  /// - Stats actualizados inmediatamente al terminar (mismo isolate = mismo box).
  /// - No depende de constraints de WorkManager (batería, red gestionada).
  ///
  /// IMPORTANTE: No llama `orchestrator.dispose()` porque los processors
  /// comparten los mismos Box<T> que el ServiceLocator. Cerrarlos rompería
  /// las instancias del main app.
  Future<void> runQueueNow() async {
    if (_isSyncing) return;

    _isSyncing = true;
    _syncError = null;
    notifyListeners();

    try {
      final orchestrator = QueueOrchestrator(logger: _logger);
      orchestrator.registerAll([
        ReportProcessor(
          supabase: _supabase,
          imageUploadRepository: _imageUploadRepository,
          logger: _logger,
        ),
        AddProductProcessor(supabase: _supabase, logger: _logger),
        VisitaProcessor(supabase: _supabase, logger: _logger),
        StockUsageProcessor(supabase: _supabase, logger: _logger),
        NotificationProcessor(supabase: _supabase, logger: _logger),
      ]);

      await orchestrator.initialize();
      await orchestrator.processAll();
      await orchestrator.cleanupAll();
      // No dispose() — los boxes son compartidos con el main isolate.
    } catch (e) {
      _syncError = e.toString();
    } finally {
      _isSyncing = false;
      await _loadData();
    }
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
    _queueSub?.cancel();
    super.dispose();
  }
}
