// lib/infra/sync/runtime/sync_runtime.dart
//
// El cableado del motor nuevo con el ciclo de vida de la app (SYNC-22,
// mobile#65, D-01 y D-02). Junta el motor de `package:sync_engine` con sus
// puertos reales y con lo que lo despierta: abrir la app, volver a primer
// plano, recuperar la red, iniciar sesión y encolar.
//
// El motor arranca SIN tipos de trabajo: nadie encola todavía. El tráfico
// sigue por la cola vieja hasta los cambios de vía (#33, #34 y #42).

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';

import '../../logging/logger_port.dart';
import 'enqueue_notifying_job_store.dart';

/// El motor armado, con sus disparadores conectados.
///
/// Lo que recibe ya está armado (el almacén, el transporte y los adaptadores de
/// sesión y conectividad): acá solo se conectan. El [SyncTriggerPort] es el
/// mismo que se le dio al adaptador de sesión, así «sesión iniciada o renovada»
/// y el resto llegan por el mismo cauce.
///
/// El [SyncProgressPort] (opcional) es el de los avisos de avance: lo publica el
/// motor y lo cierra quien lo creó.
///
/// Es dueño de lo que arma él (el motor, el puente de red y el envoltorio del
/// almacén) y de [triggers]; los adaptadores de sesión y de conectividad los
/// cierra quien los creó.
///
/// Garantías que vienen del motor y que acá solo se conservan: **un ciclo a la
/// vez** aunque lleguen varios disparos juntos (el que llega durante un ciclo
/// se anota y corre uno más al terminar), y un disparo sin trabajo pendiente
/// no hace nada.
final class SyncRuntime {
  SyncRuntime({
    required JobStore store,
    required JobTransport transport,
    required SessionPort session,
    required ConnectivityPort connectivity,
    required SyncTriggerPort triggers,
    SyncProgressPort? progress,
    SyncClock clock = const SystemClock(),
    LoggerPort logger = const NullLogger(),
    Duration enqueueDebounce = const Duration(seconds: 2),
  }) : _triggers = triggers,
       _logger = logger,
       jobStore = EnqueueNotifyingJobStore(inner: store, triggers: triggers),
       _network = NetworkTriggerBridge(
         connectivity: connectivity,
         triggers: triggers,
       ) {
    engine = SyncEngine(
      store: store,
      transport: transport,
      session: session,
      clock: clock,
      progress: progress,
      triggers: triggers,
      enqueueDebounce: enqueueDebounce,
      onError: _onEngineError,
    );
  }

  final SyncTriggerPort _triggers;
  final LoggerPort _logger;
  final NetworkTriggerBridge _network;
  bool _started = false;
  bool _disposed = false;

  /// El motor. Lo usan la pantalla «Sincronización» y la limpieza de fotos.
  late final SyncEngine engine;

  /// El almacén **por el que se encola**: cada trabajo nuevo despierta al
  /// motor. Encolar por el almacén de adentro dejaría el trabajo esperando al
  /// próximo disparo.
  final JobStore jobStore;

  /// Empieza a escuchar la red: cada vez que vuelve, dispara un ciclo.
  ///
  /// Nunca lanza. Si el plugin de conectividad falla, el motor sigue vivo con
  /// los demás disparadores y el error queda en el log.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    try {
      await _network.start();
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Sync runtime: no se pudo leer la red',
        ctx: {
          'event': 'sync_runtime_network_failed',
          'error': error.toString(),
          'stack': stackTrace.toString(),
        },
      );
    }
  }

  /// La app arrancó con sesión (también en frío, sin pasar por el login).
  void appStarted() => _triggers.fire(SyncTriggerReason.appStarted);

  /// La app volvió a primer plano.
  void appResumed() => _triggers.fire(SyncTriggerReason.appResumed);

  /// El piletero inició sesión: lo pendiente de ese usuario sale ya.
  void sessionStarted() => _triggers.fire(SyncTriggerReason.sessionChanged);

  /// La app pasa a segundo plano: lo que esperaba la ventana de 2 s para
  /// agruparse sale ya, porque después de irse la app puede no volver a tener
  /// turno. Devuelve cuando no queda ningún ciclo corriendo. Nunca lanza.
  Future<void> appPaused() async {
    if (_disposed) return;
    try {
      await engine.flush();
    } on Object catch (error, stackTrace) {
      _onEngineError(error, stackTrace);
    }
  }

  void _onEngineError(Object error, StackTrace stackTrace) {
    _logger.error(
      'Sync runtime: falló un ciclo del motor',
      exception: error,
      stackTrace: stackTrace,
      ctx: {'event': 'sync_engine_cycle_failed', 'error': error.toString()},
    );
  }

  /// Apaga el motor y lo que lo despierta. Un ciclo que ya estaba en curso
  /// termina de registrar lo que el servidor contestó.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _network.dispose();
    await engine.dispose();
    _triggers.dispose();
  }
}
