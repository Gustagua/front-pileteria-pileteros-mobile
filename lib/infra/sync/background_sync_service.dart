// lib/infra/sync/background_sync_service.dart
//
// Lo que queda de las tareas de fondo del sistema operativo (Workmanager).
//
// Hasta SYNC-26 (mobile#42) este servicio era el ÚNICO procesador de las colas
// de subida: una tarea de fondo en otro proceso, con sus propias copias de los
// boxes de Hive (D-01, D-03) y con un token de sesión prestado (D-11). Con el
// cambio de vía de reportes y fotos ya no queda nada que procese: todo lo que
// sube pasa por el motor nuevo (`lib/infra/sync/runtime/`), con la app abierta.
//
// Qué hace ahora:
//
// - **Cancela** todas las tareas de Workmanager que una versión anterior dejó
//   programadas (`retireLegacyTasks`).
// - Conserva el **punto de entrada** de la tarea de fondo (`_callbackDispatcher`)
//   con el mismo nombre, pero **inerte**: devuelve «listo» sin abrir Hive. Si el
//   sistema dispara igual una tarea vieja, no puede tocar los datos (§5.13 de
//   sync-mobile.md). Se borra en una versión posterior (mobile#44).
// - `scheduleImmediateSync` ya no programa ninguna tarea: le pide un ciclo al
//   motor, que es lo que los botones «Reintentar» y «Sincronizar» siempre
//   quisieron.
//
// Lo retirado (procesadores, `QueueOrchestrator`, el cliente del worker) queda
// en el repo, marcado, hasta que #44 retire la cola vieja.

import 'package:workmanager/workmanager.dart';

import '../logging/logger_port.dart';
import '../network/connectivity_service.dart';
import 'immediate_sync_scheduler.dart';

/// Configuración que tenía la sincronización en background. Ya no se usa para
/// programar nada; queda para no romper a quien la construye.
class BackgroundSyncConfig {
  const BackgroundSyncConfig({
    this.syncIntervalMinutes = 15,
    this.initialDelaySeconds = 30,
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

/// Puente entre quien pide «subí ya» y el motor de sincronización.
class BackgroundSyncService implements ImmediateSyncScheduler {
  BackgroundSyncService({
    required LoggerPort logger,
    required ConnectivityService connectivityService,
    Future<void> Function()? requestSync,
    Future<void> Function()? requestEnqueuedSync,
    this.config = const BackgroundSyncConfig(),
  })  : _logger = logger,
        _requestSync = requestSync,
        _requestEnqueuedSync = requestEnqueuedSync,
        _connectivityService = connectivityService;

  static const String taskName = 'gpg_background_sync';
  static const String taskTag = 'sync';

  final LoggerPort _logger;
  // ignore: unused_field
  final ConnectivityService _connectivityService;
  final BackgroundSyncConfig config;

  /// Pide un ciclo al motor nuevo. Se lee de afuera porque el motor se arma
  /// después de este servicio (y puede no haber arrancado).
  final Future<void> Function()? _requestSync;

  /// Pide un ciclo por haber encolado algo (no por un pedido del piletero).
  final Future<void> Function()? _requestEnqueuedSync;

  bool _isInitialized = false;

  /// Registra el punto de entrada inerte de la tarea de fondo. Hace falta para
  /// que una tarea vieja que el sistema dispare igual caiga en una función que
  /// no hace nada y no en un error.
  Future<void> initialize() async {
    if (_isInitialized) return;
    await Workmanager().initialize(_callbackDispatcher);
    _isInitialized = true;
  }

  /// Cancela todas las tareas de Workmanager que dejó una versión anterior (la
  /// subida periódica, la inmediata, la limpieza de borradores). Es seguro
  /// llamarla en cada arranque: sin tareas programadas no hace nada.
  Future<void> retireLegacyTasks() async {
    if (!_isInitialized) await initialize();
    await Workmanager().cancelAll();
    _logger.info('Tareas de fondo anteriores canceladas', ctx: {
      'event': 'workmanager_legacy_tasks_cancelled',
    });
  }

  /// Pide un ciclo de sincronización al motor nuevo, ya. No programa ninguna
  /// tarea de fondo. Nunca lanza: un fallo queda en el log.
  ///
  /// Es un **pedido del piletero** (los botones de Ajustes, «Reintentar»): el
  /// ciclo manda ya lo que espera su próximo intento por una falla pasajera.
  /// Para avisar que se encoló algo nuevo (una visita) usar
  /// [notifyJobEnqueued], que respeta esa espera.
  @override
  Future<void> scheduleImmediateSync() => _ask(_requestSync);

  /// Avisa al motor que se encoló algo y que lo saque pronto, **respetando** la
  /// espera de lo que falló hace poco (ADR-005, punto 2: encolar algo nuevo no
  /// es «Sincronizar ahora»). Nunca lanza: un fallo queda en el log.
  Future<void> notifyJobEnqueued() => _ask(_requestEnqueuedSync);

  Future<void> _ask(Future<void> Function()? request) async {
    if (request == null) return;
    try {
      await request();
    } catch (e) {
      _logger.warn('No se pudo pedir un ciclo al motor', ctx: {
        'event': 'sync_request_failed',
        'error': e.toString(),
      });
    }
  }
}

/// Punto de entrada de la tarea de fondo. **Inerte**: no abre Hive ni toca
/// ningún dato, y devuelve «listo» para que el sistema no la reintente.
///
/// Tiene que ser top-level y conservar su nombre: una tarea que una versión
/// anterior dejó programada puede dispararse una vez más antes de cancelarse.
@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async => true);
}
