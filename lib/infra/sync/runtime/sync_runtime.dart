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

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../background_grace/background_grace.dart';
import '../measurement/sync_measurement_recorder.dart';
import 'enqueue_notifying_job_store.dart';
import 'sync_exit_grace.dart';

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
/// Las [cycleTasks] (opcionales) corren después de subir, en cada ciclo, con los
/// mismos disparadores: hoy es la bajada de catálogos (SYNC-28).
///
/// La [PhotoUploadPolicy] (opcional) decide si el carril de fotos puede salir
/// con la red de ahora: con «Subir fotos solo con Wi-Fi» (SYNC-33) las fotos
/// esperan el Wi-Fi y los datos salen igual. Sin ella, las fotos salen con
/// cualquier red.
///
/// El [BackgroundGrace] (opcional, solo iOS) es la prórroga al salir de la app:
/// con él, [appPaused] pide la prórroga, manda primero los datos y, si está por
/// vencer, corta limpio y deja el trabajo `pendiente` (M-38b). Sin él, salir es
/// solo mandar ya lo que esperaba.
///
/// La [SyncMeasurementRecorder] (opcional) anota la medición de SYNC-34: acá
/// solo se le avisa cuándo mirar la cola (al abrir, al volver y al salir) y
/// cuándo sacar lo juntado (al salir). Lo que mide lo ve en el almacén y en el
/// ciclo, no en este archivo.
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
    PhotoUploadPolicy photoPolicy = const AlwaysUploadPhotos(),
    BackgroundGrace? backgroundGrace,
    SyncMeasurementRecorder? measurement,
    List<SyncCycleTask> cycleTasks = const [],
    SyncClock clock = const SystemClock(),
    LoggerPort logger = const NullLogger(),
    Duration enqueueDebounce = const Duration(seconds: 2),
  }) : _triggers = triggers,
       _measurement = measurement,
       _session = session,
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
      photoPolicy: photoPolicy,
      cycleTasks: cycleTasks,
      enqueueDebounce: enqueueDebounce,
      onError: _onEngineError,
    );
    if (backgroundGrace != null) {
      _exit = SyncExitGrace(
        engine: engine,
        grace: backgroundGrace,
        pendingWork: _pendingWork,
        progress: progress,
        logger: logger,
      )..start();
    }
  }

  final SyncTriggerPort _triggers;
  final SyncMeasurementRecorder? _measurement;
  final SessionPort _session;
  SyncExitGrace? _exit;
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
  void appStarted() {
    _triggers.fire(SyncTriggerReason.appStarted);
    unawaited(_measurement?.queueSnapshot());
  }

  /// La app volvió a primer plano. Si había salido con la prórroga de iOS, el
  /// motor deja de estar cortado antes de que llegue el disparo.
  void appResumed() {
    _exit?.comeBack();
    _triggers.fire(SyncTriggerReason.appResumed);
    unawaited(_measurement?.queueSnapshot());
  }

  /// El piletero cambió una preferencia que decide qué sale (hoy, «Subir fotos
  /// solo con Wi-Fi»): lo que esperaba por ella sale ya, o se avisa que espera.
  void preferenceChanged() =>
      _triggers.fire(SyncTriggerReason.preferenceChanged);

  /// El piletero inició sesión: lo pendiente de ese usuario sale ya.
  void sessionStarted() => _triggers.fire(SyncTriggerReason.sessionChanged);

  /// La app pasa a segundo plano: lo que esperaba la ventana de 2 s para
  /// agruparse sale ya, porque después de irse la app puede no volver a tener
  /// turno. Devuelve cuando no queda ningún ciclo corriendo. Nunca lanza.
  ///
  /// En iOS, además, pide la prórroga: salen primero los datos pendientes, la
  /// foto en curso sigue mientras alcance y, antes de que venza, el motor corta
  /// y la foto queda `pendiente` (ver [SyncExitGrace]).
  Future<void> appPaused() async {
    if (_disposed) return;
    try {
      final exit = _exit;
      if (exit != null) {
        await exit.leave();
      } else {
        await engine.flush();
      }
    } on Object catch (error, stackTrace) {
      _onEngineError(error, stackTrace);
    }
    // Lo juntado sale ahora: después de irse, la app puede no tener otro turno.
    await _measurement?.flush();
    await _measurement?.queueSnapshot();
  }

  /// Lo que falta enviar del usuario actual (para la prórroga al salir).
  Future<PendingWork> _pendingWork() async {
    final owner = _session.currentUserId;
    if (owner == null) return const PendingWork();
    var jobs = 0;
    var photos = 0;
    for (final job in await jobStore.list(ownerId: owner)) {
      if (job.state != JobState.pending && job.state != JobState.inFlight) {
        continue;
      }
      jobs++;
      if (job.lane == JobLane.photos) photos++;
    }
    return PendingWork(jobs: jobs, photos: photos);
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
    await _exit?.dispose();
    await _network.dispose();
    await engine.dispose();
    _triggers.dispose();
  }
}
