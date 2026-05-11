// lib/infra/sync/sync_engine.dart
//
// Motor de sincronización para catálogos.
// El procesamiento de cola de uploads se maneja por WorkManager
// (background_sync_service.dart) para funcionar con app cerrada.

import 'dart:async';

import '../logging/logger_port.dart';
import '../network/connectivity_service.dart';
import '../../domain/repositories/catalog_repository.dart';

/// Estado del motor de sincronización.
enum SyncEngineState {
  idle,
  syncingCatalogs,
  error,
}

/// Resultado de una operación de sincronización.
class SyncEngineResult {
  const SyncEngineResult({
    required this.success,
    this.catalogItemsUpdated = 0,
    this.duration = Duration.zero,
    this.errorMessage,
  });

  final bool success;
  final int catalogItemsUpdated;
  final Duration duration;
  final String? errorMessage;
}

/// Motor de sincronización de catálogos.
///
/// Coordina:
/// 1. Delta sync de catálogos (hoteles, piscinas, productos, etc.)
/// 2. Auto-sync cuando recupera conectividad
///
/// NOTA: El procesamiento de cola de uploads se maneja exclusivamente
/// por WorkManager (BackgroundSyncService) para evitar race conditions
/// y funcionar con la app cerrada.
class SyncEngine {
  SyncEngine({
    required CatalogRepository catalogRepository,
    required ConnectivityService connectivityService,
    required LoggerPort logger,
    Future<bool> Function()? ensureSession,
  })  : _catalogRepository = catalogRepository,
        _connectivityService = connectivityService,
        _logger = logger,
        _ensureSession = ensureSession;

  final CatalogRepository _catalogRepository;
  final ConnectivityService _connectivityService;
  final LoggerPort _logger;
  final Future<bool> Function()? _ensureSession;

  final _stateController = StreamController<SyncEngineState>.broadcast();
  final _resultController = StreamController<SyncEngineResult>.broadcast();

  SyncEngineState _state = SyncEngineState.idle;
  bool _isSyncing = false;

  /// Estado actual del motor.
  SyncEngineState get state => _state;

  /// True si está sincronizando.
  bool get isSyncing => _isSyncing;

  /// Stream de cambios de estado.
  Stream<SyncEngineState> get stateChanges => _stateController.stream;

  /// Stream de resultados de sincronización.
  Stream<SyncEngineResult> get results => _resultController.stream;

  StreamSubscription<ConnectivityState>? _connectivitySubscription;
  bool _autoSyncEnabled = false;

  void _setState(SyncEngineState newState) {
    _state = newState;
    _stateController.add(newState);
  }

  /// Inicia el motor de sincronización con auto-sync cuando hay conectividad.
  void start() {
    if (_autoSyncEnabled) return;
    _autoSyncEnabled = true;

    _logger.info('SyncEngine started', ctx: {'event': 'sync_engine_start'});

    // Escuchar cambios de conectividad
    _connectivitySubscription = _connectivityService.stateChanges.listen(
      (status) {
        if (status.isOnline && !_isSyncing) {
          // Sincronizar catálogos cuando recuperamos conexión
          _logger.debug('Connectivity restored, triggering catalog sync');
          syncCatalogs();
        }
      },
    );

    // Sync inicial si hay conexión
    _connectivityService.checkConnectivity().then((status) {
      if (status.isOnline) {
        syncCatalogs();
      }
    });
  }

  /// Detiene el motor de sincronización automática.
  void stop() {
    _autoSyncEnabled = false;
    _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    _logger.info('SyncEngine stopped', ctx: {'event': 'sync_engine_stop'});
  }

  /// Sincroniza catálogos (delta sync).
  Future<SyncEngineResult> syncCatalogs() async {
    if (_isSyncing) {
      _logger.warn('Sync already in progress, skipping');
      return const SyncEngineResult(
        success: false,
        errorMessage: 'Sincronización ya en progreso',
      );
    }

    // Verificar conectividad
    final connectivity = await _connectivityService.checkConnectivity();
    if (!connectivity.isOnline) {
      _logger.info('No connectivity, skipping sync');
      return const SyncEngineResult(
        success: false,
        errorMessage: 'Sin conexión a internet',
      );
    }

    // Validar sesión SDK antes de sincronizar
    if (_ensureSession != null) {
      final hasSession = await _ensureSession!();
      if (!hasSession) {
        _logger.warn('Sync skipped: no valid SDK session');
        return const SyncEngineResult(
          success: false,
          errorMessage: 'Sin sesión válida',
        );
      }
    }

    _isSyncing = true;
    final stopwatch = Stopwatch()..start();
    int catalogItems = 0;
    String? errorMessage;

    try {
      _setState(SyncEngineState.syncingCatalogs);
      _logger.info('Starting catalog sync');

      final catalogResult = await _catalogRepository.syncAll();
      if (catalogResult.isFailure) {
        _logger.warn('Catalog sync failed', ctx: {
          'error': catalogResult.error.toString(),
        });
        errorMessage = 'Error sincronizando catálogos';
      } else {
        _logger.info('Catalog sync completed');
        // TODO: obtener count real de items actualizados
      }

      stopwatch.stop();
      _setState(SyncEngineState.idle);

      final result = SyncEngineResult(
        success: errorMessage == null,
        catalogItemsUpdated: catalogItems,
        duration: stopwatch.elapsed,
        errorMessage: errorMessage,
      );

      _resultController.add(result);
      return result;
    } catch (e, st) {
      stopwatch.stop();
      _logger.error('Sync failed with exception', exception: e, stackTrace: st);
      _setState(SyncEngineState.error);

      final result = SyncEngineResult(
        success: false,
        duration: stopwatch.elapsed,
        errorMessage: e.toString(),
      );

      _resultController.add(result);
      return result;
    } finally {
      _isSyncing = false;
    }
  }

  /// Alias para syncCatalogs() para compatibilidad.
  Future<SyncEngineResult> syncAll() => syncCatalogs();

  /// Libera recursos.
  void dispose() {
    stop();
    _stateController.close();
    _resultController.close();
  }
}
