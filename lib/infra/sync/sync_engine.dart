// lib/infra/sync/sync_engine.dart
//
// Fachada de la sincronización de catálogos. La subida de reportes, fotos,
// productos y visitas la hace el motor de `package:sync_engine`
// (`runtime/sync_runtime.dart`), con la app abierta.

import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;

import '../network/connectivity_service.dart';
import '../../domain/core/result.dart';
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
    this.skipped = false,
  });

  /// Había otra bajada en curso: no se hizo nada ni es un fallo.
  final bool skipped;

  final bool success;
  final int catalogItemsUpdated;
  final Duration duration;
  final String? errorMessage;
}

/// Fachada de la bajada de catálogos (hoteles, piscinas, productos, etc.).
///
/// Revisa la red y la sesión, avisa el estado a las pantallas y delega en el
/// repositorio (que lee los cambios con el cursor del servidor).
///
/// **No se despierta sola** (SYNC-28, D-25): la bajada corre dentro del ciclo
/// del motor nuevo (`CatalogDownloadTask`), con los mismos disparadores que la
/// subida: abrir la app, volver a primer plano, recuperar la red, iniciar
/// sesión, encolar y «Sincronizar ahora». Acá solo se pide a mano.
///
/// NOTA: El procesamiento de cola de uploads lo hace el motor de
/// `package:sync_engine`, no esta clase.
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

  bool _autoSyncEnabled = false;

  void _setState(SyncEngineState newState) {
    _state = newState;
    _stateController.add(newState);
  }

  /// Compatibilidad: antes arrancaba una bajada propia al abrir y al volver la
  /// red. Eso ahora lo hace el ciclo del motor (ver la nota de la clase), así
  /// que no despierta nada.
  void start() {
    if (_autoSyncEnabled) return;
    _autoSyncEnabled = true;
    _logger.info('SyncEngine started', ctx: {'event': 'sync_engine_start'});
  }

  /// Compatibilidad con [start].
  void stop() {
    _autoSyncEnabled = false;
    _logger.info('SyncEngine stopped', ctx: {'event': 'sync_engine_stop'});
  }

  /// Sincroniza catálogos: lee los cambios desde el cursor del servidor.
  Future<SyncEngineResult> syncCatalogs() => _run(
        'Starting catalog sync',
        _catalogRepository.syncAll,
      );

  /// «Forzar resincronización»: baja todo y reemplaza al final. Sin red o con
  /// un fallo, el catálogo del teléfono queda como estaba.
  Future<SyncEngineResult> forceResync() => _run(
        'Starting forced catalog resync',
        _catalogRepository.forceResync,
      );

  Future<SyncEngineResult> _run(
    String label,
    Future<Result<void, Failure>> Function() action,
  ) async {
    if (_isSyncing) {
      _logger.warn('Sync already in progress, skipping');
      return const SyncEngineResult(
        success: false,
        skipped: true,
        errorMessage: 'Sincronización ya en progreso',
      );
    }

    // Verificar conectividad
    final connectivity = await _connectivityService.checkConnectivity();
    if (!connectivity.isOnline) {
      _logger.info('No connectivity, skipping sync');
      return const SyncEngineResult(
        success: false,
        errorMessage: 'Sin conexión a internet. Se conserva el catálogo que '
            'ya tenés en el teléfono; conectate y probá de nuevo.',
      );
    }

    // Validar sesión SDK antes de sincronizar
    if (_ensureSession != null) {
      final hasSession = await _ensureSession();
      if (!hasSession) {
        _logger.warn('Sync skipped: no valid SDK session');
        return const SyncEngineResult(
          success: false,
          errorMessage: 'No se pudo validar tu sesión. Se conserva el catálogo '
            'que ya tenés en el teléfono; conectate, volvé a iniciar sesión si '
            'hace falta y probá de nuevo.',
        );
      }
    }

    // Otra bajada pudo arrancar mientras se esperaba la red o la sesión.
    if (_isSyncing) {
      return const SyncEngineResult(
        success: false,
        skipped: true,
        errorMessage: 'Sincronización ya en progreso',
      );
    }

    _isSyncing = true;
    final stopwatch = Stopwatch()..start();
    int catalogItems = 0;
    String? errorMessage;

    try {
      _setState(SyncEngineState.syncingCatalogs);
      _logger.info(label);

      final catalogResult = await action();
      if (catalogResult.isFailure) {
        _logger.warn('Catalog sync failed', ctx: {
          'error': catalogResult.error.toString(),
        });
        errorMessage = catalogResult.error is NetworkFailure
            ? 'Sin conexión con el servidor. Se conserva el catálogo que '
                'ya tenés en el teléfono; probá de nuevo con conexión.'
            : 'No se pudieron actualizar los catálogos. Se conserva el '
                'catálogo que ya tenés en el teléfono; probá de nuevo en un '
                'rato.';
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
