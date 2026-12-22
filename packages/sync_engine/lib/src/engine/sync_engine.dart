import 'dart:async';

import '../model/job.dart';
import '../model/job_result.dart';
import '../model/progress.dart';
import '../ports/clock.dart';
import '../ports/cycle_task.dart';
import '../ports/job_store.dart';
import '../ports/job_transport.dart';
import '../ports/photo_upload_policy.dart';
import '../ports/progress_port.dart';
import '../ports/session.dart';
import '../ports/trigger_port.dart';
import 'retry_backoff.dart';
import 'sync_outcome.dart';

/// El motor: toma de la cola los trabajos listos del usuario actual, los manda
/// por el transporte y registra lo que el servidor contestó.
///
/// Es el núcleo del motor de Colportores portado y recortado sobre los puertos
/// de este paquete (sin respaldo a Drive, sin bajada por filas, sin tiempo
/// real). Conserva sus garantías:
///
/// - **Un ciclo a la vez.** Un disparo que llega durante un ciclo no arranca
///   otro en paralelo: queda anotado y corre uno más al terminar. «Sincronizar
///   ahora» sí espera su turno y corre el suyo.
/// - **Nada se queda en vuelo.** Al primer ciclo, todo lo que figure `inFlight`
///   vuelve a `pending` (el proceso arrancó: nada puede estar viajando de
///   verdad). En cada ciclo siguiente, lo que lleve más de [inFlightLease].
///   Un error inesperado del transporte devuelve el trabajo a `pending` antes
///   de propagarse.
/// - **Sin sesión no es un error del trabajo.** Un 401 devuelve el trabajo a
///   `pending` sin sumar intentos, corta el ciclo y deja [unauthorizedSince];
///   solo un ciclo que funcionó lo limpia (quedarse sin red no).
/// - **Un 429 frena toda la subida** hasta su `Retry-After` (tope
///   [maxRetryAfter]; sin encabezado, [defaultRetryAfter]) y el motor
///   despierta solo al vencer la espera. La espera es en memoria.
/// - **Lo que el servidor rechaza para siempre queda visible** ([errorQueue])
///   y solo vuelve con [requeue] o se va con [discard]. Nada se reintenta solo.
/// - **Una falla pasajera es del trabajo, no del ciclo.** Un [JobRetry] deja
///   al trabajo en `pending` con una espera creciente ([RetryBackoff]: 15 s,
///   30 s, 1 min, 2 min, tope 5 min) y el ciclo sigue con el próximo trabajo
///   listo: un reporte trabado no frena al siguiente, y lo que depende de él
///   espera a que salga. **No hay máximo de intentos.** Solo la falla de red
///   ([JobRetry.networkDown]) corta el ciclo, y esa no pone espera al trabajo:
///   sale apenas vuelve la red.
/// - **«Sincronizar ahora» no espera esas esperas.** El disparo manual manda ya
///   los trabajos que esperan por una falla pasajera (sin red, 5xx, tiempo
///   agotado), sin esperar su próximo intento, **una sola vez por ciclo**: el
///   que vuelve a fallar queda con su espera nueva y no se retoma en el mismo
///   ciclo. Los demás disparos (abrir, volver, recuperar la red, el
///   temporizador) respetan la espera. Tampoco se saltea la de un 429 (frena
///   todo el ciclo, el manual incluido) ni toca lo inválido (solo [requeue]
///   lo vuelve a poner en la cola).
/// - **El orden no depende del reloj.** Entre los listos sale primero el de
///   menor secuencia, y lo que depende de otro no sale antes de que ese esté
///   `done`, aunque la hora del teléfono retroceda.
/// - **Cada trabajo es de un usuario.** Solo sale, se reintenta o se descarta
///   lo del usuario con sesión; lo de otro queda intacto en la cola.
/// - **Sin timer periódico**: despiertan los disparos de [SyncTriggerPort], el
///   temporizador de la espera de un 429, la espera de [enqueueDebounce] para
///   agrupar lo encolado y **un único temporizador de reintento** para el
///   trabajo cuya espera vence primero (solo con el motor vivo).
///
/// - **Dos carriles, intercalados.** En cada vuelta del ciclo sale primero lo
///   que esté listo en el carril de datos (llamadas chicas) y solo cuando no
///   queda nada de datos sale **una** foto; al terminarla se vuelve a mirar los
///   datos, porque esa foto pudo destrabar a otro trabajo o pudo entrar algo
///   nuevo. Una visita o las mediciones de un reporte nunca esperan detrás de
///   los megas de las fotos de otro.
/// - **«Subir fotos solo con Wi-Fi».** Antes de tomar una foto el motor le
///   pregunta a la [PhotoUploadPolicy]; si contesta que espere, el carril de
///   fotos no sale y las fotos quedan `pending`, sin gastar intento ni cambiar
///   de estado. Los datos del reporte y las visitas salen igual, con la red que
///   haya. El aviso de avance lo dice ([SyncProgress.photosWaitForWifi]) con los
///   bytes que faltan. Una foto que ya estaba viajando termina; la siguiente
///   espera.
/// - **Avisos de avance.** Se publica al empezar, después de cada trabajo y al
///   terminar: cuántos faltan, cuántos bytes de fotos faltan y qué se está
///   enviando ahora con su avance (`active`). Solo el motor publica.
/// - **Una sesión que se abre despierta al motor**: el cambio de usuario
///   (`SessionPort.changes`) a un usuario con sesión dispara un ciclo.
///
/// - **Se puede cortar limpio** ([interrupt]): lo que viaja en ese momento
///   vuelve a `pending` sin gastar intento y no sale nada más hasta [resume].
///   Es lo que hace la app cuando vence la prórroga de iOS al salir.
///
/// El motor no es dueño de los puertos que recibe: no los cierra al hacer
/// [dispose].
final class SyncEngine {
  SyncEngine({
    required JobStore store,
    required JobTransport transport,
    required SessionPort session,
    SyncClock clock = const SystemClock(),
    SyncProgressPort? progress,
    SyncTriggerPort? triggers,
    this.photoPolicy = const AlwaysUploadPhotos(),
    this.cycleTasks = const [],
    this.enqueueDebounce = const Duration(seconds: 2),
    this.inFlightLease = const Duration(minutes: 10),
    this.maxRetryAfter = const Duration(seconds: 60),
    this.defaultRetryAfter = const Duration(seconds: 5),
    this.retryBackoff = const RetryBackoff(),
    this.onError,
  }) : _store = store,
       _transport = transport,
       _session = session,
       _clock = clock,
       _progress = progress {
    _triggerSub = triggers?.triggers.listen(_onTrigger);
    _sessionSub = session.changes.listen(_onSessionChanged);
  }

  final JobStore _store;
  final JobTransport _transport;
  final SessionPort _session;
  final SyncClock _clock;
  final SyncProgressPort? _progress;

  /// Decide si el carril de fotos puede salir con la red de ahora. Sin
  /// restricción por defecto.
  final PhotoUploadPolicy photoPolicy;

  /// Lo que corre después de subir, en cada ciclo que subió sin cortarse (la
  /// bajada de catálogos, SYNC-28). Ver [SyncCycleTask].
  final List<SyncCycleTask> cycleTasks;

  /// Espera a que termine una ráfaga de trabajos encolados antes de arrancar un
  /// ciclo: un reporte con tres fotos son cuatro encolados seguidos y tiene que
  /// ser un ciclo, no cuatro. [flush] la salta cuando hace falta ya.
  final Duration enqueueDebounce;

  /// Cuánto puede estar un trabajo `inFlight` antes de darlo por colgado.
  final Duration inFlightLease;

  /// Lo más que el motor frena la subida por un 429, venga lo que venga en el
  /// `Retry-After`: un encabezado de una hora dejaría al piletero sin subir
  /// toda la jornada.
  final Duration maxRetryAfter;

  /// Cuánto frena la subida un 429 sin `Retry-After` (o con uno en cero): una
  /// espera corta en vez de reintentar al instante contra un servidor que ya
  /// dijo que no da abasto.
  final Duration defaultRetryAfter;

  /// La espera de un trabajo tras cada intento fallido. Nunca abandona.
  final RetryBackoff retryBackoff;

  /// Se llama con lo que reventó en un ciclo que arrancó solo (un disparo, el
  /// temporizador del 429). Los que pide el código —[syncNow], [trigger]— lo
  /// reciben como excepción. Sin esto, un error inesperado de un adaptador
  /// pasaría sin que nadie lo vea.
  final void Function(Object error, StackTrace stackTrace)? onError;

  StreamSubscription<SyncTriggerReason>? _triggerSub;
  StreamSubscription<String?>? _sessionSub;
  ScheduledTask? _enqueueTask;
  ScheduledTask? _resumeTask;
  ScheduledTask? _retryTask;
  Future<SyncOutcome>? _running;
  SyncTriggerReason? _pending;
  bool _disposed = false;
  bool _recoveredAll = false;

  /// Cortado por [interrupt]: no arranca ni sigue ningún ciclo hasta [resume].
  bool _interrupted = false;

  /// Se completa cuando [interrupt] corta el envío que está en el aire.
  Completer<void>? _abortSend;

  DateTime? _throttledUntil;
  DateTime? _unauthorizedSince;
  bool _offline = false;

  /// La transferencia que está corriendo ahora y lo último que se contó de la
  /// cola. Con eso el avance de una foto se publica en el acto, sin releer el
  /// almacén en cada trozo que sube.
  ActiveTransfer? _active;
  _QueueCounts _counts = const _QueueCounts();

  /// Cuándo volver a probar tras una falla de red, por si la red no avisa que
  /// volvió (un portal cautivo, un Wi-Fi sin salida). Los trabajos no esperan:
  /// salen apenas llega cualquier disparo.
  DateTime? _networkProbeAt;
  DateTime? _lastFullSyncAt;

  /// Desde cuándo el servidor contesta 401, o `null` si la sesión funciona.
  ///
  /// El 401 es transitorio (los trabajos quedan en `pending` y no se pierde
  /// ninguno), pero con la renovación del token rota el piletero reintentaría
  /// para siempre sin que nada se lo diga: esto es lo que lo cubre. Interesa
  /// **desde cuándo**, no la última vez. Solo lo limpia un ciclo que funcionó:
  /// no saber si la sesión anda no es saber que anda.
  DateTime? get unauthorizedSince => _unauthorizedSince;

  /// Hasta cuándo la subida está frenada por un 429, o `null`.
  DateTime? get throttledUntil => _currentThrottle();

  /// Termina cuando no queda ningún ciclo corriendo ni anotado. Los tests lo
  /// esperan en vez de dormir.
  Future<void> get settled async {
    while (_running != null) {
      try {
        await _running;
      } on Object {
        // El que pidió ese ciclo recibe el error; acá solo se espera.
      }
    }
  }

  /// «Sincronizar ahora»: sube lo pendiente **ya**, aunque haya un ciclo en
  /// curso (espera su turno y corre uno propio, para que el botón nunca quede
  /// sin hacer nada). Manda ya los trabajos que esperan su próximo intento por
  /// una falla pasajera. No se saltea la espera de un 429 ni toca lo inválido.
  Future<SyncOutcome> syncNow() {
    _verifyAlive();
    return _start(SyncTriggerReason.manual);
  }

  /// Un disparo automático. Si ya hay un ciclo en curso, queda anotado y corre
  /// otro al terminar; la respuesta es un [SyncOutcome.skipped].
  Future<SyncOutcome> trigger(SyncTriggerReason reason) {
    _verifyAlive();
    return _start(reason);
  }

  /// Dispara ya lo que esté esperando la ventana de [enqueueDebounce] y espera
  /// a que no quede nada corriendo.
  ///
  /// La app la llama cuando no puede esperar: al pasar a segundo plano. Si
  /// vuelve antes de que el dato salga, la promesa de «se envía solo» no vale
  /// nada.
  Future<void> flush() async {
    _verifyAlive();
    final task = _enqueueTask;
    if (task != null && task.isActive) {
      task.cancel();
      _enqueueTask = null;
      await _start(SyncTriggerReason.jobEnqueued);
    }
    await settled;
  }

  /// Corta limpio lo que está haciendo el motor, porque la app está por perder
  /// el turno (venció la prórroga de iOS al salir).
  ///
  /// - El trabajo que viaja en este momento vuelve a `pending`, **sin gastar un
  ///   intento**: no falló, lo cortamos nosotros. Nunca queda `inFlight`.
  /// - No se toma ningún trabajo más, y los disparos que lleguen no arrancan
  ///   ciclos, hasta que se llame a [resume].
  /// - El envío cortado no se espera: si el transporte todavía lo estaba
  ///   subiendo, su resultado se ignora. Si llegó a terminar en el servidor, el
  ///   próximo envío del mismo trabajo recibe «ya estaba» (los envíos son
  ///   idempotentes), así que lo peor que puede pasar es repetir una foto.
  ///
  /// Es síncrono; quien necesite saber cuándo terminó el corte espera
  /// [settled]. Llamarlo dos veces no hace nada más.
  void interrupt() {
    if (_disposed) return;
    _interrupted = true;
    final abort = _abortSend;
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  /// La app volvió: el motor deja de estar cortado. No dispara un ciclo por sí
  /// mismo: lo que estaba pendiente sale con el próximo disparo (volver a
  /// primer plano lo es).
  void resume() => _interrupted = false;

  /// Lo que la cola tiene ahora, para pintar la pantalla antes de que llegue
  /// el primer aviso.
  Future<SyncProgress> progressNow() {
    _verifyAlive();
    return _computeProgress();
  }

  /// Los trabajos rechazados del usuario actual, para mostrarlos. Cada uno trae
  /// su `lastError` y su comando completo, así la pantalla puede decir de qué
  /// reporte se trata. El `id` es lo que aceptan [requeue] y [discard].
  Future<List<SyncJob>> errorQueue() async {
    _verifyAlive();
    final owner = _session.currentUserId;
    if (owner == null) return const [];
    return _store.list(state: JobState.invalid, ownerId: owner);
  }

  /// `invalid` → `pending`, tras corregir el dato. No dispara un ciclo: la
  /// pantalla sigue con [syncNow] y el piletero ve el resultado de ese intento.
  ///
  /// Solo trabajos del usuario actual: uno ajeno se trata como inexistente
  /// ([SyncStoreError] `notFound`).
  Future<void> requeue(String jobId) async {
    _verifyAlive();
    final job = await _store.get(jobId);
    final owner = _session.currentUserId;
    if (job == null || owner == null || job.ownerId != owner) {
      throw SyncStoreError(
        SyncStoreErrorKind.notFound,
        'no hay un trabajo $jobId del usuario actual',
      );
    }
    await _store.requeue(jobId);
    await _publish();
  }

  /// «Reintentar todos los fallidos»: devuelve cuántos reencoló. Uno que el
  /// servidor vuelva a rechazar vuelve a la cola de error con su motivo.
  Future<int> requeueAllInvalid() async {
    _verifyAlive();
    final failed = await errorQueue();
    for (final job in failed) {
      await _store.requeue(job.id);
    }
    if (failed.isNotEmpty) await _publish();
    return failed.length;
  }

  /// Saca de la cola de error, para siempre, lo que no tiene arreglo. Arrastra
  /// a lo que depende de cada uno (descartar un reporte descarta sus fotos).
  /// Devuelve los ids borrados. Solo descarta trabajos `invalid` **del usuario
  /// actual**: lo demás se ignora (lo de otro usuario no se toca nunca).
  ///
  /// Borra, no archiva: el trabajo no subió y no va a subir. Lo que se pierde
  /// es el intento, no el dato de negocio.
  Future<List<String>> discard(Iterable<String> jobIds) async {
    _verifyAlive();
    final owner = _session.currentUserId;
    if (owner == null) return const [];
    final removed = <String>[];
    for (final id in jobIds) {
      final job = await _store.get(id);
      if (job == null || job.ownerId != owner) continue;
      if (job.state != JobState.invalid) continue;
      removed.addAll(await _store.discard(id));
    }
    if (removed.isNotEmpty) await _publish();
    return removed;
  }

  /// Borra los trabajos hechos hace más de [retention] (y que nadie espera).
  Future<int> purge({Duration retention = const Duration(days: 7)}) =>
      _store.purgeDone(before: _clock.now().subtract(retention));

  /// Apaga el motor: cancela las esperas y deja de escuchar disparos. Un ciclo
  /// que ya estaba en curso termina de registrar lo que el servidor contestó.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _enqueueTask?.cancel();
    _enqueueTask = null;
    _resumeTask?.cancel();
    _resumeTask = null;
    _retryTask?.cancel();
    _retryTask = null;
    await _triggerSub?.cancel();
    _triggerSub = null;
    await _sessionSub?.cancel();
    _sessionSub = null;
  }

  // --- disparos ---------------------------------------------------------------

  void _onTrigger(SyncTriggerReason reason) {
    if (_disposed) return;
    if (reason == SyncTriggerReason.jobEnqueued) {
      _enqueueTask?.cancel();
      _enqueueTask = _clock.schedule(enqueueDebounce, () {
        _enqueueTask = null;
        _fire(SyncTriggerReason.jobEnqueued);
      });
    } else {
      _fire(reason);
    }
  }

  /// Se inició (o cambió) la sesión: lo pendiente de ese usuario sale ya. Un
  /// cierre de sesión no dispara nada: no hay a quién enviarle.
  void _onSessionChanged(String? userId) {
    if (_disposed || userId == null) return;
    _fire(SyncTriggerReason.sessionChanged);
  }

  /// Arranca un ciclo sin que nadie lo espere (un disparo, un temporizador).
  void _fire(SyncTriggerReason reason) {
    if (_disposed) return;
    unawaited(_start(reason).then<void>((_) {}, onError: _report));
  }

  void _report(Object error, StackTrace stackTrace) =>
      onError?.call(error, stackTrace);

  void _verifyAlive() {
    if (_disposed) throw StateError('este SyncEngine ya fue dispose()');
  }

  Future<SyncOutcome> _start(SyncTriggerReason reason) async {
    if (_disposed || _interrupted) {
      return SyncOutcome(reason: reason, skipped: true);
    }

    // Un solo ciclo por vez: dos en paralelo se pisarían los trabajos en vuelo
    // y mandarían el mismo dos veces.
    if (_running != null) {
      // Un disparo automático no insiste: lo pendiente ya está en la cola y
      // sale en el ciclo que corre o en el siguiente. Pero se anota, para no
      // tirar la señal (por ejemplo, volvió la red durante un ciclo).
      if (reason != SyncTriggerReason.manual) {
        _pending = reason;
        return SyncOutcome(reason: reason, skipped: true);
      }
      // El manual sí: el piletero apretó el botón y tiene que pasar algo.
      while (_running != null) {
        try {
          await _running;
        } on Object {
          // Ese error es de quien pidió aquel ciclo.
        }
      }
    }

    final cycle = _cycle(reason).whenComplete(() {
      _running = null;
      final next = _pending;
      if (next != null) {
        _pending = null;
        _fire(next);
      }
    });
    _running = cycle;
    return cycle;
  }

  // --- el ciclo ---------------------------------------------------------------

  Future<SyncOutcome> _cycle(SyncTriggerReason reason) async {
    // Tras un 429 no se sube nada hasta que venza su Retry-After.
    final throttled = _currentThrottle();
    if (throttled != null) {
      await _publish();
      return SyncOutcome(reason: reason, throttledUntil: throttled);
    }

    await _publish(syncing: true);

    // Lo que quedó colgado en vuelo vuelve a la cola. La primera vez, todo: el
    // proceso recién arrancó y nada puede estar viajando. Después, solo lo que
    // pasó el lease, en **cada** ciclo y no una vez por arranque: un trabajo
    // que se colgó con la app abierta no espera a que alguien la reinicie.
    final now = _clock.now();
    if (_recoveredAll) {
      await _store.recoverInFlight(now: now, olderThan: inFlightLease);
    } else {
      await _store.recoverInFlight(now: now);
      _recoveredAll = true;
    }

    // Ninguna espera dura más que la máxima, aunque el reloj del teléfono
    // haya retrocedido: la espera se guarda como hora absoluta y, sin esto, un
    // retroceso de días la dejaría días más lejos.
    await _store.clampWaits(now: now, atMost: retryBackoff.max);

    var sent = 0;
    var invalidated = 0;
    var retried = 0;
    // Solo el disparo manual ignora la espera de los reintentos. Lo que falla
    // de nuevo en este ciclo no se retoma en el mismo ciclo.
    final ignoreWaits = reason == SyncTriggerReason.manual;
    final retriedHere = <String>{};
    DateTime? networkProbeAt;
    JobResult? failure;
    try {
      while (!_disposed && !_interrupted) {
        // El dueño se lee en cada vuelta: si la sesión se cierra o cambia de
        // usuario a mitad del ciclo, no sale nada más con la sesión de otro.
        final owner = _session.currentUserId;
        if (owner == null) {
          failure = const JobNeedsSession();
          break;
        }
        final job = await _claimNext(
          owner,
          ignoreWaits: ignoreWaits,
          exceptIds: retriedHere,
        );
        if (job == null) break;
        if (_interrupted) {
          // Lo cortaron mientras se tomaba el trabajo: no llegó a salir.
          await _store.markPending(job.id, countAttempt: false);
          break;
        }

        final JobResult? sentResult;
        final abort = _abortSend = Completer<void>();
        try {
          _startTransfer(job);
          final sending = _transport.send(
            job,
            onProgress: (sent, total) => _advanceTransfer(job, sent, total),
          );
          sentResult = await Future.any<JobResult?>([
            sending,
            abort.future.then<JobResult?>((_) => null),
          ]);
          if (sentResult == null) {
            // Cortado: el envío sigue por su cuenta y su resultado ya no
            // importa (ver [interrupt]); que reviente tampoco.
            unawaited(sending.then<void>((_) {}, onError: (_) {}));
          }
        } on Object {
          // Un adaptador que explota (un bug, un OOM) no deja el trabajo en
          // vuelo: un trabajo colgado es un reporte que no sube nunca más.
          _active = null;
          await _store.markPending(job.id, countAttempt: false);
          rethrow;
        } finally {
          if (identical(_abortSend, abort)) _abortSend = null;
        }
        _active = null;
        if (sentResult == null) {
          // El trabajo queda `pending`, no `inFlight`, y sin gastar intento.
          await _store.markPending(job.id, countAttempt: false);
          break;
        }
        final result = sentResult;

        switch (result) {
          case final JobDone done:
            // «Ya estaba» (`done.alreadyExisted`) es un éxito igual que el
            // otro: el servidor lo tiene.
            await _store.markDone(
              job.id,
              at: _clock.now(),
              result: done.result,
            );
            sent++;
            _offline = false;
            _unauthorizedSince = null;
          case JobInvalid(:final error):
            await _store.markInvalid(job.id, error: error);
            invalidated++;
            _offline = false;
            _unauthorizedSince = null;
          case final JobRetry retry:
            // El intento que acaba de fallar es el número `attempts + 1`.
            final attempt = job.attempts + 1;
            if (retry.networkDown) {
              // Sin red no tiene sentido probar con el próximo: se corta el
              // ciclo. El trabajo no espera (sale apenas vuelva la red); el
              // motor solo deja armada una prueba por si la red no avisa.
              await _store.markPending(job.id, error: retry.error);
              _offline = true;
              networkProbeAt = _clock.now().add(retryBackoff.delayFor(attempt));
              failure = retry;
            } else {
              // Falla de este trabajo: espera creciente (o la que pidió el
              // servidor, con el mismo tope) y el ciclo sigue con el resto.
              await _store.markPending(
                job.id,
                error: retry.error,
                nextAttemptAt: _clock.now().add(_retryWait(retry, attempt)),
              );
              retried++;
              retriedHere.add(job.id);
              _offline = false;
            }
          case JobNeedsSession():
            await _store.markPending(job.id, countAttempt: false);
            _unauthorizedSince ??= _clock.now();
            failure = result;
          case JobThrottled(:final retryAfter):
            await _store.markPending(job.id, countAttempt: false);
            _offline = false;
            _throttle(retryAfter);
            failure = result;
        }
        if (failure != null) break;
        // El avance: cada trabajo que sale baja lo que falta.
        await _publish(syncing: true);
      }
      if (failure == null) await _runCycleTasks(reason);
    } finally {
      _active = null;
      // Siempre se avisa cómo quedó la cola, también si algo reventó.
      await _publish(cycleFinished: failure == null);
    }
    _networkProbeAt = networkProbeAt;
    await _armRetry();

    return SyncOutcome(
      reason: reason,
      sent: sent,
      invalidated: invalidated,
      retried: retried,
      throttledUntil: _currentThrottle(),
      failure: failure,
    );
  }

  /// Le da el turno a lo que baja datos, después de la subida. Nunca lanza: lo
  /// que explote se informa y el ciclo termina igual (la subida ya quedó
  /// registrada).
  Future<void> _runCycleTasks(SyncTriggerReason reason) async {
    for (final task in cycleTasks) {
      if (_disposed || _interrupted) return;
      final owner = _session.currentUserId;
      if (owner == null) return;
      try {
        await task.run(SyncCycleContext(ownerId: owner, reason: reason));
      } on Object catch (error, stackTrace) {
        _report(error, stackTrace);
      }
    }
  }

  // --- los carriles -----------------------------------------------------------

  /// El próximo trabajo que puede salir, ya pasado a `inFlight`, o `null` si no
  /// hay ninguno. **Datos antes que fotos**: solo si no hay nada listo en el
  /// carril de datos se toma una foto. Cada vuelta del ciclo vuelve a preguntar,
  /// así lo que entró durante una foto, o lo que esa foto destrabó, pasa antes
  /// que la foto siguiente.
  Future<SyncJob?> _claimNext(
    String owner, {
    bool ignoreWaits = false,
    Set<String> exceptIds = const {},
  }) async {
    for (final lane in const [JobLane.data, JobLane.photos]) {
      if (lane == JobLane.photos &&
          await _photoVerdict(reportErrors: true) !=
              PhotoUploadVerdict.allowed) {
        // Las fotos esperan el Wi-Fi: siguen `pending`, intactas.
        continue;
      }
      final claimed = await _store.claimReady(
        ownerId: owner,
        now: _clock.now(),
        lane: lane,
        limit: 1,
        ignoreWaits: ignoreWaits,
        exceptIds: exceptIds,
      );
      if (claimed.isNotEmpty) return claimed.single;
    }
    return null;
  }

  /// Lo que dice la política de fotos ahora. Si la política falla, las fotos
  /// esperan: ante la duda no se gastan datos que el piletero pidió no gastar
  /// (los datos del reporte no dependen de esto).
  Future<PhotoUploadVerdict> _photoVerdict({bool reportErrors = false}) async {
    try {
      return await photoPolicy.check();
    } on Object catch (error, stackTrace) {
      if (reportErrors) _report(error, stackTrace);
      return PhotoUploadVerdict.waitForWifi;
    }
  }

  // --- el avance de lo que se está enviando -----------------------------------

  void _startTransfer(SyncJob job) {
    _active = ActiveTransfer(
      jobId: job.id,
      type: job.type,
      group: job.group,
      totalBytes: job.sizeBytes,
    );
    _publishActive();
  }

  /// Lo que el transporte avisa mientras sube un archivo. Un aviso tardío de un
  /// envío que ya terminó se ignora.
  void _advanceTransfer(SyncJob job, int sent, int total) {
    final current = _active;
    if (_disposed || current == null || current.jobId != job.id) return;
    _active = ActiveTransfer(
      jobId: job.id,
      type: job.type,
      group: job.group,
      sentBytes: sent < 0 ? 0 : sent,
      totalBytes: total > 0 ? total : current.totalBytes,
    );
    _publishActive();
  }

  /// Publica la transferencia en curso con lo último que se contó de la cola,
  /// sin leer el almacén: es síncrono, así los avisos salen en orden.
  void _publishActive() {
    final port = _progress;
    if (port == null || _disposed) return;
    port.publish(
      SyncProgress(
        phase: SyncPhase.syncing,
        pendingJobs: _counts.pending,
        invalidJobs: _counts.invalid,
        pendingBytes: _counts.pendingBytesLeft(_active),
        pendingPhotos: _counts.pendingPhotos,
        active: _active,
        lastFullSyncAt: _lastFullSyncAt,
        photosWaitForWifi: _counts.photosWaitForWifi,
      ),
    );
  }

  // --- los reintentos -------------------------------------------------------

  /// Cuánto espera un trabajo que falló por el intento número [attempt]: lo que
  /// pidió el servidor (con el tope del reintento) o, si no pidió nada, la
  /// espera creciente.
  Duration _retryWait(JobRetry retry, int attempt) {
    final asked = retry.after;
    if (asked == null || asked <= Duration.zero) {
      return retryBackoff.delayFor(attempt);
    }
    return asked > retryBackoff.max ? retryBackoff.max : asked;
  }

  /// Deja armado **un solo** temporizador, para lo que venza primero: la espera
  /// del trabajo que antes puede volver a salir o la prueba tras una falla de
  /// red. Lo que entró durante la espera no vuelve a avisar: sin esto quedaría
  /// `pending` hasta el próximo disparo.
  Future<void> _armRetry() async {
    _retryTask?.cancel();
    _retryTask = null;
    if (_disposed) return;
    final now = _clock.now();
    DateTime? next = _networkProbeAt;
    final owner = _session.currentUserId;
    if (owner != null) {
      final waiting = await _store.list(state: JobState.pending, ownerId: owner);
      for (final job in waiting) {
        final at = job.nextAttemptAt;
        if (at == null || !at.isAfter(now)) continue;
        if (next == null || at.isBefore(next)) next = at;
      }
    }
    // Mientras se leía la cola otro ciclo pudo armar el suyo: gana el último.
    if (_disposed || next == null) return;
    // Tampoco el temporizador espera más que el tope (reloj retrocedido).
    final limit = now.add(retryBackoff.max);
    if (next.isAfter(limit)) next = limit;
    _retryTask?.cancel();
    _retryTask = _clock.schedule(next.difference(now), () {
      _retryTask = null;
      _fire(SyncTriggerReason.retryTimer);
    });
  }

  // --- el 429 -----------------------------------------------------------------

  /// Hasta cuándo sigue frenada la subida, o `null`. Una espera vencida se
  /// descarta acá mismo, y también una que quedó más lejos que [maxRetryAfter]
  /// (la hora del teléfono retrocedió: sin esto la subida quedaría frenada
  /// horas).
  DateTime? _currentThrottle() {
    final until = _throttledUntil;
    if (until == null) return null;
    final now = _clock.now();
    if (now.isBefore(until) && !until.isAfter(now.add(maxRetryAfter))) {
      return until;
    }
    _throttledUntil = null;
    _resumeTask?.cancel();
    _resumeTask = null;
    return null;
  }

  /// Frena la subida lo que pidió el servidor, con tope [maxRetryAfter]; sin
  /// pedido (o en cero) espera [defaultRetryAfter]. Si ya había una espera más
  /// larga, no se acorta. Deja armado el temporizador que reanuda al vencer.
  void _throttle(Duration? requested) {
    final wait = requested == null || requested <= Duration.zero
        ? defaultRetryAfter
        : requested;
    final until = _clock.now().add(wait > maxRetryAfter ? maxRetryAfter : wait);
    final current = _throttledUntil;
    if (current == null || until.isAfter(current)) _throttledUntil = until;
    _armResume();
  }

  /// Programa un solo ciclo para cuando venza la espera. Lo que entró durante
  /// la espera y se descartó no vuelve a avisar: sin este temporizador quedaría
  /// `pending` hasta el próximo disparo. Si el servidor vuelve a contestar 429,
  /// la espera nueva arma el siguiente: a lo sumo un intento por cada
  /// `Retry-After`, nunca una ráfaga.
  void _armResume() {
    _resumeTask?.cancel();
    _resumeTask = null;
    final until = _throttledUntil;
    if (until == null || _disposed) return;
    final remaining = until.difference(_clock.now());
    _resumeTask = _clock.schedule(
      remaining > Duration.zero ? remaining : Duration.zero,
      () {
        _resumeTask = null;
        if (_disposed) return;
        // Si el reloj todavía no llegó (se atrasó, o la espera se renovó), se
        // vuelve a esperar lo que falta en vez de perder el aviso.
        if (_currentThrottle() != null) {
          _armResume();
          return;
        }
        // Como Colportores, que reanuda con el disparador de conectividad.
        _fire(SyncTriggerReason.networkRestored);
      },
    );
  }

  // --- avisos -----------------------------------------------------------------

  Future<void> _publish({
    bool syncing = false,
    bool cycleFinished = false,
  }) async {
    final port = _progress;
    if (port == null || _disposed) return;
    final progress = await _computeProgress(
      syncing: syncing,
      cycleFinished: cycleFinished,
    );
    if (_disposed) return;
    port.publish(progress);
  }

  Future<SyncProgress> _computeProgress({
    bool syncing = false,
    bool cycleFinished = false,
  }) async {
    final owner = _session.currentUserId;
    var pending = 0;
    var invalid = 0;
    var pendingBytes = 0;
    var pendingPhotos = 0;
    if (owner != null) {
      for (final job in await _store.list(ownerId: owner)) {
        switch (job.state) {
          case JobState.pending || JobState.inFlight:
            pending++;
            if (job.lane == JobLane.photos) {
              pendingBytes += job.sizeBytes;
              pendingPhotos++;
            }
          case JobState.invalid:
            invalid++;
          case JobState.done:
            break;
        }
      }
    }
    // Solo se pregunta si hay fotos que esperar: sin fotos no hay nada que
    // avisar. Con una foto en viaje la respuesta fue «puede salir».
    final photosWait =
        pendingPhotos > 0 &&
        await _photoVerdict() != PhotoUploadVerdict.allowed;
    _counts = _QueueCounts(
      pending: pending,
      invalid: invalid,
      pendingBytes: pendingBytes,
      pendingPhotos: pendingPhotos,
      photosWaitForWifi: photosWait,
    );
    if (cycleFinished && pending == 0) _lastFullSyncAt = _clock.now();

    final throttledUntil = _currentThrottle();
    final SyncPhase phase;
    if (syncing) {
      phase = SyncPhase.syncing;
    } else if (owner == null || _unauthorizedSince != null) {
      phase = SyncPhase.needsSession;
    } else if (throttledUntil != null) {
      phase = SyncPhase.waiting;
    } else if (_offline) {
      phase = SyncPhase.offline;
    } else {
      phase = SyncPhase.idle;
    }

    return SyncProgress(
      phase: phase,
      pendingJobs: pending,
      invalidJobs: invalid,
      pendingBytes: _counts.pendingBytesLeft(syncing ? _active : null),
      pendingPhotos: pendingPhotos,
      active: syncing ? _active : null,
      lastFullSyncAt: _lastFullSyncAt,
      waitingUntil: phase == SyncPhase.waiting ? throttledUntil : null,
      photosWaitForWifi: photosWait,
    );
  }
}

/// Lo último que se contó de la cola del usuario actual.
final class _QueueCounts {
  const _QueueCounts({
    this.pending = 0,
    this.invalid = 0,
    this.pendingBytes = 0,
    this.pendingPhotos = 0,
    this.photosWaitForWifi = false,
  });

  final int pending;
  final int invalid;

  /// Lo que pesan las fotos que faltan, **enteras** (la que está subiendo
  /// incluida).
  final int pendingBytes;

  /// Cuántas fotos faltan (la que está subiendo incluida).
  final int pendingPhotos;

  /// Hay fotos pendientes y la política las deja esperando.
  final bool photosWaitForWifi;

  /// Lo que falta de verdad: a lo que pesan las fotos que faltan se le resta lo
  /// que ya se envió de la que está subiendo.
  int pendingBytesLeft(ActiveTransfer? active) {
    final left = pendingBytes - (active?.sentBytes ?? 0);
    return left < 0 ? 0 : left;
  }
}
