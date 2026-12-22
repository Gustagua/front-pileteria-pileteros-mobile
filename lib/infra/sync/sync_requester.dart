import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;

// lib/infra/sync/sync_requester.dart
//
// Puente entre quien pide «subí ya» (los botones de Ajustes, «Reintentar», una
// visita recién encolada) y el motor de sincronización.
//
// Antes vivía dentro de `BackgroundSyncService`, junto con Workmanager. Con la
// cola vieja y las tareas de fondo retiradas (SYNC-40, mobile#44) quedó solo
// esto: el motor corre con la app abierta y no hay tarea de fondo del sistema.
// Sin plataforma, así que se prueba en un test normal.

/// Pide ciclos al motor nuevo. No sabe del motor: recibe qué hacer por
/// parámetro, porque el motor se arma después y puede no haber arrancado.
class SyncRequester {
  SyncRequester({
    required LoggerPort logger,
    Future<void> Function()? requestSync,
    Future<void> Function()? requestEnqueuedSync,
  })  : _logger = logger,
        _requestSync = requestSync,
        _requestEnqueuedSync = requestEnqueuedSync;

  final LoggerPort _logger;

  /// Pide un ciclo manual al motor.
  final Future<void> Function()? _requestSync;

  /// Pide un ciclo por haber encolado algo (no por un pedido del piletero).
  final Future<void> Function()? _requestEnqueuedSync;

  /// Pide un ciclo de sincronización al motor, ya. Nunca lanza: un fallo queda
  /// en el log.
  ///
  /// Es un **pedido del piletero** (los botones de Ajustes, «Reintentar»): el
  /// ciclo manda ya lo que espera su próximo intento por una falla pasajera.
  /// Para avisar que se encoló algo nuevo (una visita) usar
  /// [notifyJobEnqueued], que respeta esa espera.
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
