// lib/infra/sync/jobs/visita_job_enqueuer.dart
//
// Cambio de vía de las visitas (SYNC-24, mobile#34): la entrada y la salida de
// un hotel se encolan en el motor nuevo, no en la cola vieja
// (`visita_queue_box`), que deja de escribirse.
//
// Decisión de Cristian (18/12/2026, «Usuarios hoy»): no hay nadie usando la
// app, así que no se migran los ítems de la cola vieja ni se emparejan las
// visitas que D-17 dejó con identificadores distintos. Lo que haya quedado en
// `visita_queue_box` no se envía ni se toca (lo retira #44).

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../../../domain/core/result.dart';

/// Aviso cuando la entrada no se pudo guardar en el almacén del motor. Dice
/// qué pasó y qué hacer; la entrada no quedó registrada.
const String visitEntryNotSavedMessage =
    'No pudimos guardar la entrada a este hotel en este momento. '
    'Cerrá y volvé a abrir la app, y probá de nuevo.';

/// Lo mismo para la salida: la visita sigue abierta en el teléfono.
const String visitExitNotSavedMessage =
    'No pudimos guardar la salida de este hotel en este momento. '
    'Cerrá y volvé a abrir la app, y probá de nuevo.';

/// Id del trabajo de la entrada de [visitaId].
///
/// Sale de la clave de idempotencia que ya tenían las visitas (`visitaId` y
/// tipo), así que encolar dos veces la misma entrada (doble toque, reintento
/// tras una falla a mitad de camino) deja un solo trabajo.
String visitEntryJobId(String visitaId) => 'visit-entry-$visitaId';

/// Id del trabajo de la salida de [visitaId] (ver [visitEntryJobId]).
String visitExitJobId(String visitaId) => 'visit-exit-$visitaId';

/// Encola en el motor nuevo la entrada y la salida de una visita.
///
/// El servidor es idempotente por `(visita_id, tipo)` (`registrar_ingreso`,
/// backend#39): el payload lleva el `visitaId` y el transporte pone el tipo.
/// Una salida espera a su entrada mientras esa entrada siga en el almacén
/// (D-18); si la entrada ya salió y se purgó, el servidor responde «ya estaba»
/// o `entrada_pendiente` (reintentable) y no hace falta esperar.
final class VisitaJobEnqueuer {
  VisitaJobEnqueuer({
    required JobStore? Function() jobStore,
    Future<bool> Function()? isOffline,
    LoggerPort logger = const NullLogger(),
  }) : _jobStore = jobStore,
       _isOffline = isOffline,
       _logger = logger;

  /// Se lee en cada llamada: el motor puede no haber arrancado todavía.
  final JobStore? Function() _jobStore;

  /// Dice si el teléfono está sin red al encolar (marca «registrado sin
  /// conexión»). Sin esta función, o si falla, se manda `false`.
  final Future<bool> Function()? _isOffline;
  final LoggerPort _logger;

  /// Guarda la entrada en el almacén del motor, a nombre de [ownerId]. El motor
  /// se despierta solo (el almacén que se pasa avisa al encolar).
  ///
  /// [timestamp] es la hora que registró la pantalla (la misma que quedó en el
  /// caché local). Nunca lanza: si no se pudo guardar, devuelve la falla y no
  /// queda nada a medias. Devuelve si se registró **sin conexión**.
  Future<Result<bool, Failure>> enqueueEntry({
    required String visitaId,
    required String ownerId,
    required String cuentaId,
    required DateTime timestamp,
    double? latitud,
    double? longitud,
  }) async {
    final store = _jobStore();
    if (store == null) {
      return _noStore('visit_entry_enqueue_no_store', visitaId, entry: true);
    }
    final offline = await _offline();
    try {
      await store.enqueue(
        NewJob(
          id: visitEntryJobId(visitaId),
          type: JobType.visitEntry,
          ownerId: ownerId,
          createdAt: DateTime.now(),
          group: visitaId,
          payload: _payload(
            visitaId: visitaId,
            cuentaId: cuentaId,
            timestamp: timestamp,
            latitud: latitud,
            longitud: longitud,
            offline: offline,
          ),
        ),
      );
    } on Object catch (error, stackTrace) {
      return _storeFailed(
        'visit_entry_enqueue_failed',
        visitaId,
        error,
        stackTrace,
        entry: true,
      );
    }
    _logger.info(
      'Entrada de visita encolada',
      ctx: {'event': 'visit_entry_enqueued', 'visitaId': visitaId},
    );
    return Result.success(offline);
  }

  /// Guarda la salida en el almacén del motor. Si la entrada de [visitaId]
  /// todavía está en el almacén, la salida espera a que esté hecha.
  Future<Result<bool, Failure>> enqueueExit({
    required String visitaId,
    required String ownerId,
    required String cuentaId,
    required DateTime timestamp,
    double? latitud,
    double? longitud,
  }) async {
    final store = _jobStore();
    if (store == null) {
      return _noStore('visit_exit_enqueue_no_store', visitaId, entry: false);
    }
    final offline = await _offline();
    try {
      final entryId = visitEntryJobId(visitaId);
      final entry = await store.get(entryId);
      await store.enqueue(
        NewJob(
          id: visitExitJobId(visitaId),
          type: JobType.visitExit,
          ownerId: ownerId,
          createdAt: DateTime.now(),
          group: visitaId,
          dependsOn: entry == null ? const [] : [entryId],
          payload: _payload(
            visitaId: visitaId,
            cuentaId: cuentaId,
            timestamp: timestamp,
            latitud: latitud,
            longitud: longitud,
            offline: offline,
          ),
        ),
      );
    } on Object catch (error, stackTrace) {
      return _storeFailed(
        'visit_exit_enqueue_failed',
        visitaId,
        error,
        stackTrace,
        entry: false,
      );
    }
    _logger.info(
      'Salida de visita encolada',
      ctx: {'event': 'visit_exit_enqueued', 'visitaId': visitaId},
    );
    return Result.success(offline);
  }

  /// La entrada de [visitaId] sigue en el motor sin confirmar el servidor
  /// (pendiente, en vuelo o inválida). Si el almacén no se puede leer, se
  /// dice que no: el que pregunta cae en su comportamiento de antes.
  Future<bool> hasUnconfirmedEntry(String visitaId) =>
      _unconfirmed(visitEntryJobId(visitaId));

  /// La salida de [visitaId] sigue en el motor sin confirmar el servidor.
  Future<bool> hasUnconfirmedExit(String visitaId) =>
      _unconfirmed(visitExitJobId(visitaId));

  Future<bool> _unconfirmed(String jobId) async {
    final store = _jobStore();
    if (store == null) return false;
    try {
      final job = await store.get(jobId);
      return job != null && job.state != JobState.done;
    } on Object catch (error, stackTrace) {
      _logger.error(
        'No se pudo leer el estado de un trabajo de visita',
        exception: error,
        stackTrace: stackTrace,
        ctx: {'event': 'visit_job_read_failed', 'jobId': jobId},
      );
      return false;
    }
  }

  Future<bool> _offline() async {
    final isOffline = _isOffline;
    if (isOffline == null) return false;
    try {
      return await isOffline();
    } on Object {
      return false;
    }
  }

  Map<String, Object?> _payload({
    required String visitaId,
    required String cuentaId,
    required DateTime timestamp,
    required bool offline,
    double? latitud,
    double? longitud,
  }) => {
    'p_visita_id': visitaId,
    'p_cuenta_id': cuentaId,
    // `timestamptz` en el servidor: con zona, para no correr la hora (D-19).
    'p_timestamp': timestamp.toUtc().toIso8601String(),
    'p_latitud': ?latitud,
    'p_longitud': ?longitud,
    'p_registrado_offline': offline,
  };

  Result<bool, Failure> _noStore(
    String event,
    String visitaId, {
    required bool entry,
  }) {
    _logger.error(
      'Visita no encolada: el almacén del motor no arrancó',
      ctx: {'event': event, 'visitaId': visitaId},
    );
    return Result.failure(
      UnexpectedFailure(
        message: entry ? visitEntryNotSavedMessage : visitExitNotSavedMessage,
      ),
    );
  }

  Result<bool, Failure> _storeFailed(
    String event,
    String visitaId,
    Object error,
    StackTrace stackTrace, {
    required bool entry,
  }) {
    _logger.error(
      'Visita no encolada: falló el almacén del motor',
      exception: error,
      stackTrace: stackTrace,
      ctx: {'event': event, 'visitaId': visitaId},
    );
    return Result.failure(
      UnexpectedFailure(
        message: entry ? visitEntryNotSavedMessage : visitExitNotSavedMessage,
      ),
    );
  }
}
