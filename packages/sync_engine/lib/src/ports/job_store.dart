import '../model/job.dart';

/// Por qué el almacén rechazó una operación.
enum SyncStoreErrorKind {
  /// El trabajo no cumple las reglas del modelo (id o dueño vacíos, payload que
  /// no es JSON, dependencia repetida o hacia sí mismo).
  invalidJob,

  /// Declara una dependencia que no existe en el almacén ni antes en el lote.
  unknownDependency,

  /// El trabajo no existe.
  notFound,

  /// El trabajo no está en un estado desde el que se pueda hacer eso.
  invalidTransition,
}

/// Una operación que rompe las reglas del almacén. No es una falla de
/// infraestructura: es un error de quien lo usa.
final class SyncStoreError implements Exception {
  const SyncStoreError(this.kind, this.message);

  final SyncStoreErrorKind kind;
  final String message;

  @override
  String toString() => 'SyncStoreError(${kind.name}): $message';
}

/// La cola persistente. Una sola, para todo lo que sube.
///
/// Lo implementan el almacén en memoria (`InMemoryJobStore`, para tests) y el
/// `HiveJobStore` de la app. Los dos tienen que pasar `runJobStoreContract`
/// (`package:sync_engine/testing.dart`).
///
/// Todas las operaciones son atómicas: o se hacen enteras o no se hace
/// ninguna. El almacén **no mira el reloj**: toda hora entra por parámetro. Lo
/// que devuelve son copias: mutarlas no cambia lo guardado.
abstract interface class JobStore {
  /// Encola [job] en `pending` con la próxima secuencia. Si ya existe un
  /// trabajo con ese id no hace nada y devuelve el que estaba (el id es la
  /// clave de idempotencia).
  ///
  /// Lanza [SyncStoreError] si [job] no cumple el modelo o declara una
  /// dependencia que no existe.
  Future<SyncJob> enqueue(NewJob job);

  /// Encola todos los de [jobs], en ese orden, **en una sola escritura**: un
  /// reporte y sus fotos entran juntos o no entra ninguno. Un trabajo puede
  /// depender de otro que va antes en el mismo lote. Devuelve un trabajo por
  /// cada elemento de [jobs], en el mismo orden (con la regla de idempotencia
  /// de [enqueue]).
  Future<List<SyncJob>> enqueueAll(List<NewJob> jobs);

  /// El trabajo con ese id, o `null`.
  Future<SyncJob?> get(String id);

  /// Los trabajos que cumplen todos los filtros dados, en orden de secuencia.
  Future<List<SyncJob>> list({
    JobState? state,
    String? ownerId,
    String? group,
    JobLane? lane,
  });

  /// Toma hasta [limit] trabajos **listos** de [ownerId] y los pasa a
  /// `inFlight` (con [SyncJob.inFlightSince] en [now]), en orden de secuencia.
  ///
  /// Un trabajo está listo si está `pending`, es de [ownerId], su
  /// [SyncJob.nextAttemptAt] es `null` o no es posterior a [now], y **todas**
  /// sus dependencias están `done`. Una dependencia `invalid` o ausente lo deja
  /// esperando. Con [lane] solo mira ese carril. No toca [SyncJob.attempts].
  ///
  /// Con [ignoreWaits] la espera de un reintento ([SyncJob.nextAttemptAt]) no
  /// cuenta: sale ya lo que espera por una falla pasajera. No cambia nada más
  /// (dueño, dependencias, estado) ni borra la espera guardada. [exceptIds]
  /// deja afuera esos ids: el motor lo usa para no volver a tomar, en el mismo
  /// ciclo, un trabajo que acaba de fallar.
  Future<List<SyncJob>> claimReady({
    required String ownerId,
    required DateTime now,
    JobLane? lane,
    int limit = 1,
    bool ignoreWaits = false,
    Set<String> exceptIds = const {},
  });

  /// `inFlight` → `done`, con [at] como [SyncJob.finishedAt] y [result] como
  /// [SyncJob.result].
  Future<SyncJob> markDone(
    String id, {
    required DateTime at,
    Map<String, Object?>? result,
  });

  /// `inFlight` → `pending`. Suma un intento salvo que [countAttempt] sea
  /// `false` (sin sesión, 429). [nextAttemptAt] es la espera; con `null` puede
  /// salir de inmediato. Guarda [error] si viene; si no, conserva el anterior.
  Future<SyncJob> markPending(
    String id, {
    DateTime? nextAttemptAt,
    JobError? error,
    bool countAttempt = true,
  });

  /// `inFlight` → `invalid`, con su [error]. Los que dependen de él siguen
  /// esperando.
  Future<SyncJob> markInvalid(String id, {required JobError error});

  /// `invalid` → `pending`, a pedido del usuario: limpia el error, los
  /// intentos y la espera.
  Future<SyncJob> requeue(String id);

  /// Descarta [id] **y todo lo que depende de él, directa o indirectamente**.
  /// Devuelve los ids borrados, en orden de secuencia. Si [id] no existe,
  /// devuelve una lista vacía. Si alguno de los afectados está `inFlight`,
  /// lanza [SyncStoreError] y no borra nada.
  Future<List<String>> discard(String id);

  /// Acorta toda espera guardada que sea mayor que `now + atMost` hasta ese
  /// valor y devuelve cuántas acortó. Solo toca [SyncJob.nextAttemptAt] de los
  /// `pending`: no cambia el estado, los intentos ni el error.
  ///
  /// La espera de un reintento se guarda como hora absoluta. Si el reloj del
  /// teléfono retrocede (la hora automática, un cambio manual), una espera de
  /// segundos puede quedar días más lejos: el motor llama a esto al empezar
  /// cada ciclo, con la espera máxima de su política, para que ninguna espera
  /// dure más que eso.
  Future<int> clampWaits({required DateTime now, required Duration atMost});

  /// Rescata los `inFlight` → `pending` (sin sumar intentos) y devuelve cuántos.
  /// Con [olderThan] solo los que llevan en vuelo más que eso hasta [now]; sin
  /// él, todos (al arrancar la app, nada puede estar en vuelo de verdad).
  Future<int> recoverInFlight({required DateTime now, Duration? olderThan});

  /// Borra los `done` terminados antes de [before] y devuelve cuántos. Un
  /// trabajo hecho **no se purga mientras otro que no está hecho lo espere**,
  /// ni los de [keep] (ids que quien llama todavía necesita).
  Future<int> purgeDone({
    required DateTime before,
    Set<String> keep = const {},
  });
}
