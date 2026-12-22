/// Qué despierta al motor. Todos los disparadores son de adentro de la app:
/// no hay tareas periódicas del sistema operativo.
enum SyncTriggerReason {
  /// Arranque de la app con sesión, también el arranque en frío.
  appStarted,

  /// La app vuelve a primer plano.
  appResumed,

  /// Se recuperó la red.
  networkRestored,

  /// Se encoló algo nuevo.
  jobEnqueued,

  /// Se inició o renovó la sesión.
  sessionChanged,

  /// El piletero tocó «Sincronizar ahora».
  manual,

  /// Venció la espera de un reintento: lo arma el propio motor, con la app
  /// abierta, para el trabajo que vuelve a poder salir primero.
  retryTimer,

  /// El piletero cambió una preferencia que decide qué sale (por ejemplo,
  /// «Subir fotos solo con Wi-Fi»): lo que estaba esperando puede salir ya.
  preferenceChanged,
}

/// Los disparadores: quien los produce (el ciclo de vida de la app, la
/// conectividad, el código que encola) llama [fire]; el motor escucha
/// [triggers].
///
/// Reglas del contrato:
/// - [triggers] es un stream broadcast: no reproduce lo disparado antes de
///   suscribirse.
/// - Cada disparo llega a todos los oyentes, en el orden en que se dispararon.
/// - Disparar sin oyentes no falla.
/// - Después de [dispose] no se emite nada más y [fire] se ignora.
///
/// El motor es quien agrupa disparos seguidos (por ejemplo, los 2 segundos de
/// espera al encolar): el puerto entrega cada uno tal cual.
abstract interface class SyncTriggerPort {
  Stream<SyncTriggerReason> get triggers;

  void fire(SyncTriggerReason reason);

  /// Cierra el stream.
  void dispose();
}
