import 'dart:async';

import '../logging/logger_port.dart';
import '../network/connectivity_service.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../domain/repositories/queue_repository.dart';

/// Estado del motor de sincronización.
enum SyncEngineState {
  idle,
  syncingCatalogs,
  processingQueue,
  error,
}

/// Resultado de una operación de sincronización.
class SyncEngineResult {
  const SyncEngineResult({
    required this.success,
    this.catalogItemsUpdated = 0,
    this.reportsUploaded = 0,
    this.duration = Duration.zero,
    this.errorMessage,
  });

  final bool success;
  final int catalogItemsUpdated;
  final int reportsUploaded;
  final Duration duration;
  final String? errorMessage;
}

/// Motor de sincronización principal.
///
/// Coordina:
/// 1. Delta sync de catálogos
/// 2. Procesamiento de cola de uploads
/// 3. Manejo de conectividad
class SyncEngine {
  SyncEngine({
    required CatalogRepository catalogRepository,
    required QueueRepository queueRepository,
    required ConnectivityService connectivityService,
    required LoggerPort logger,
  })  : _catalogRepository = catalogRepository,
        _queueRepository = queueRepository,
        _connectivityService = connectivityService,
        _logger = logger;

  final CatalogRepository _catalogRepository;
  final QueueRepository _queueRepository;
  final ConnectivityService _connectivityService;
  final LoggerPort _logger;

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
          // Sincronizar cuando recuperamos conexión
          _logger.debug('Connectivity restored, triggering sync');
          syncAll();
        }
      },
    );

    // Sync inicial si hay conexión
    _connectivityService.checkConnectivity().then((status) {
      if (status.isOnline) {
        syncAll();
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

  /// Ejecuta sincronización completa.
  ///
  /// 1. Verifica conectividad
  /// 2. Sincroniza catálogos (delta)
  /// 3. Procesa cola de uploads
  Future<SyncEngineResult> syncAll() async {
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

    _isSyncing = true;
    final stopwatch = Stopwatch()..start();
    int catalogItems = 0;
    int reportsUploaded = 0;
    String? errorMessage;

    try {
      // 1. Sincronizar catálogos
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

      // 2. Procesar cola de uploads
      _setState(SyncEngineState.processingQueue);
      _logger.info('Processing upload queue');

      final queueResult = await _queueRepository.processAll();
      if (queueResult.isSuccess) {
        reportsUploaded = queueResult.value!;
        _logger.info('Queue processing completed', ctx: {
          'uploaded': reportsUploaded,
        });
      } else {
        _logger.warn('Queue processing failed', ctx: {
          'error': queueResult.error.toString(),
        });
        if (errorMessage == null) {
          errorMessage = 'Error procesando cola de envío';
        }
      }

      stopwatch.stop();
      _setState(SyncEngineState.idle);

      final result = SyncEngineResult(
        success: errorMessage == null,
        catalogItemsUpdated: catalogItems,
        reportsUploaded: reportsUploaded,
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

  /// Sincroniza solo catálogos.
  Future<SyncEngineResult> syncCatalogsOnly() async {
    if (_isSyncing) {
      return const SyncEngineResult(
        success: false,
        errorMessage: 'Sincronización ya en progreso',
      );
    }

    if (!_connectivityService.isOnline) {
      return const SyncEngineResult(
        success: false,
        errorMessage: 'Sin conexión a internet',
      );
    }

    _isSyncing = true;
    final stopwatch = Stopwatch()..start();

    try {
      _setState(SyncEngineState.syncingCatalogs);
      _logger.info('Starting catalog-only sync');

      final result = await _catalogRepository.syncAll();
      stopwatch.stop();
      _setState(SyncEngineState.idle);

      if (result.isFailure) {
        return SyncEngineResult(
          success: false,
          duration: stopwatch.elapsed,
          errorMessage: result.error.toString(),
        );
      }

      return SyncEngineResult(
        success: true,
        duration: stopwatch.elapsed,
      );
    } catch (e, st) {
      stopwatch.stop();
      _logger.error('Catalog sync failed', exception: e, stackTrace: st);
      _setState(SyncEngineState.error);

      return SyncEngineResult(
        success: false,
        duration: stopwatch.elapsed,
        errorMessage: e.toString(),
      );
    } finally {
      _isSyncing = false;
    }
  }

  /// Procesa solo la cola de uploads.
  Future<SyncEngineResult> processQueueOnly() async {
    if (_isSyncing) {
      return const SyncEngineResult(
        success: false,
        errorMessage: 'Sincronización ya en progreso',
      );
    }

    if (!_connectivityService.isOnline) {
      return const SyncEngineResult(
        success: false,
        errorMessage: 'Sin conexión a internet',
      );
    }

    _isSyncing = true;
    final stopwatch = Stopwatch()..start();

    try {
      _setState(SyncEngineState.processingQueue);
      _logger.info('Starting queue processing');

      final result = await _queueRepository.processAll();
      stopwatch.stop();
      _setState(SyncEngineState.idle);

      if (result.isFailure) {
        return SyncEngineResult(
          success: false,
          duration: stopwatch.elapsed,
          errorMessage: result.error.toString(),
        );
      }

      return SyncEngineResult(
        success: true,
        reportsUploaded: result.value!,
        duration: stopwatch.elapsed,
      );
    } catch (e, st) {
      stopwatch.stop();
      _logger.error('Queue processing failed', exception: e, stackTrace: st);
      _setState(SyncEngineState.error);

      return SyncEngineResult(
        success: false,
        duration: stopwatch.elapsed,
        errorMessage: e.toString(),
      );
    } finally {
      _isSyncing = false;
    }
  }

  /// Libera recursos.
  void dispose() {
    stop();
    _stateController.close();
    _resultController.close();
  }
}
