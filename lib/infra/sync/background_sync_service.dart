import 'dart:async';
import 'package:workmanager/workmanager.dart';

import '../logging/logger_port.dart';
import '../network/connectivity_service.dart';

/// Configuración de sincronización en background.
class BackgroundSyncConfig {
  const BackgroundSyncConfig({
    this.syncIntervalMinutes = 30,
    this.initialDelaySeconds = 60,
    this.requiresNetwork = true,
    this.requiresCharging = false,
    this.requiresDeviceIdle = false,
  });

  final int syncIntervalMinutes;
  final int initialDelaySeconds;
  final bool requiresNetwork;
  final bool requiresCharging;
  final bool requiresDeviceIdle;
}

/// Servicio de sincronización en background usando Workmanager.
class BackgroundSyncService {
  BackgroundSyncService({
    required LoggerPort logger,
    required ConnectivityService connectivityService,
    this.config = const BackgroundSyncConfig(),
  })  : _logger = logger,
        _connectivityService = connectivityService;

  static const String taskName = 'gpg_background_sync';
  static const String taskTag = 'sync';

  final LoggerPort _logger;
  final ConnectivityService _connectivityService;
  final BackgroundSyncConfig config;

  bool _isInitialized = false;

  /// Inicializa el servicio de background sync.
  Future<void> initialize() async {
    if (_isInitialized) return;

    _logger.info('Initializing background sync service');

    await Workmanager().initialize(
      _callbackDispatcher,
      isInDebugMode: false,
    );

    _isInitialized = true;
    _logger.info('Background sync service initialized');
  }

  /// Programa la sincronización periódica.
  Future<void> schedulePeriodicSync() async {
    if (!_isInitialized) {
      await initialize();
    }

    _logger.info('Scheduling periodic sync', ctx: {
      'interval_minutes': config.syncIntervalMinutes,
    });

    await Workmanager().registerPeriodicTask(
      taskName,
      taskName,
      frequency: Duration(minutes: config.syncIntervalMinutes),
      initialDelay: Duration(seconds: config.initialDelaySeconds),
      constraints: Constraints(
        networkType: config.requiresNetwork
            ? NetworkType.connected
            : NetworkType.notRequired,
        requiresCharging: config.requiresCharging,
        requiresDeviceIdle: config.requiresDeviceIdle,
      ),
      tag: taskTag,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.replace,
    );

    _logger.info('Periodic sync scheduled');
  }

  /// Programa una sincronización única inmediata.
  Future<void> scheduleImmediateSync() async {
    if (!_isInitialized) {
      await initialize();
    }

    if (!_connectivityService.isOnline) {
      _logger.warn('Cannot schedule immediate sync: offline');
      return;
    }

    _logger.info('Scheduling immediate sync');

    await Workmanager().registerOneOffTask(
      '${taskName}_immediate_${DateTime.now().millisecondsSinceEpoch}',
      taskName,
      constraints: Constraints(
        networkType: NetworkType.connected,
      ),
      tag: taskTag,
    );
  }

  /// Cancela la sincronización en background.
  Future<void> cancelSync() async {
    _logger.info('Canceling background sync');
    await Workmanager().cancelByTag(taskTag);
  }

  /// Cancela todas las tareas en background.
  Future<void> cancelAll() async {
    _logger.info('Canceling all background tasks');
    await Workmanager().cancelAll();
  }
}

/// Callback dispatcher para Workmanager.
///
/// Esta función debe ser top-level (no puede ser método de instancia).
@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    // Este código se ejecuta en un isolate separado.
    // Necesitamos re-inicializar las dependencias aquí.

    try {
      // TODO: Implementar lógica de sincronización
      // 1. Inicializar Hive
      // 2. Obtener repositorios
      // 3. Ejecutar sync

      return true;
    } catch (e) {
      // Log error (no podemos usar el logger normal aquí)
      // ignore: avoid_print
      print('[GPG/BackgroundSync] Error: $e');
      return false;
    }
  });
}
