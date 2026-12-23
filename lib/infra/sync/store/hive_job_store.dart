// lib/infra/sync/store/hive_job_store.dart
//
// El almacén de trabajos del motor nuevo sobre Hive (SYNC-21, mobile#30).
//
// Implementa `JobStore` de `package:sync_engine` y pasa la misma suite de
// contrato (`runJobStoreContract`) que el almacén en memoria. Un solo box, un
// solo isolate: cada trabajo es su JSON (`SyncJob.toJson`) bajo su id, y la
// última secuencia entregada vive en una entrada de metadatos del mismo box,
// así que un trabajo nuevo y su secuencia se escriben juntos o no se escriben.
//
// Un box dañado nunca se borra (D-20, T-22): se aparta con su nombre y fecha
// (`openBoxPreservingCorrupt`) y quien lo abre recibe el aviso. Una entrada que
// el box abrió pero que no se puede leer (por ejemplo, de una versión más
// nueva) tampoco se borra: queda en su lugar, el almacén la saltea y la
// informa.

import 'dart:async';
import 'dart:convert';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';

import '../../storage/hive_boxes.dart';
import '../../storage/safe_box_opener.dart';

/// Clave de la entrada de metadatos (última secuencia). No es un id válido.
const String kJobStoreMetaKey = '__meta__';

/// El almacén al abrirlo, con lo que haya que informar.
final class HiveJobStoreOpening {
  const HiveJobStoreOpening({
    required this.store,
    this.quarantinedPath,
    this.recoveredCount = 0,
  });

  final HiveJobStore store;

  /// Dónde quedó el archivo original si el box no abrió; `null` si abrió
  /// normalmente. El archivo apartado no se toca nunca.
  final String? quarantinedPath;

  /// Cuántas entradas se rescataron del archivo apartado (0 si ninguna).
  final int recoveredCount;

  /// Las claves de entradas que el box tiene y no se pudieron leer. Quedan en
  /// el box, sin tocar.
  List<String> get unreadableKeys => store.unreadableKeys;

  /// El box se apartó o hay entradas ilegibles: hay algo que avisar.
  bool get needsNotice => quarantinedPath != null || unreadableKeys.isNotEmpty;
}

/// [JobStore] sobre un `Box<String>` de Hive.
///
/// Todas las operaciones son atómicas y se ejecutan de a una, en orden de
/// llamada: leen y calculan sobre el estado en memoria y escriben **una sola
/// vez** en el box (`putAll` o `deleteAll`); recién si esa escritura salió bien
/// el estado en memoria cambia. Si la escritura falla, no cambió nada.
///
/// No mira el reloj: toda hora entra por parámetro.
final class HiveJobStore implements JobStore {
  HiveJobStore._(
    this._box,
    this._jobs,
    this._lastSequence,
    this.unreadableKeys,
  );

  /// Abre el box [boxName] (cifrado si hay [encryptionCipher]) sin borrarlo
  /// nunca ante un error y arma el almacén. Si el box no abre, el archivo
  /// original queda apartado y el resultado lo dice (`quarantinedPath`).
  ///
  /// [directoryPath] es la carpeta donde Hive guarda el box (la misma con la
  /// que se inicializó Hive).
  static Future<HiveJobStoreOpening> open({
    required String directoryPath,
    String boxName = HiveBoxes.syncJobs,
    HiveCipher? encryptionCipher,
    LoggerPort logger = const NullLogger(),
    DateTime? now,
  }) async {
    final opened = await openBoxPreservingCorrupt<String>(
      boxName,
      directoryPath: directoryPath,
      logger: logger,
      now: now,
      encryptionCipher: encryptionCipher,
    );
    final store = HiveJobStore.fromBox(opened.box, logger: logger);
    return HiveJobStoreOpening(
      store: store,
      quarantinedPath: opened.quarantinedPath,
      recoveredCount: opened.recoveredCount,
    );
  }

  /// Arma el almacén sobre un box ya abierto: lee todo lo que tenga.
  factory HiveJobStore.fromBox(
    Box<String> box, {
    LoggerPort logger = const NullLogger(),
  }) {
    final jobs = <String, SyncJob>{};
    final unreadable = <String>[];
    var lastSequence = 0;
    for (final key in box.keys) {
      final raw = box.get(key);
      if (key == kJobStoreMetaKey) {
        final sequence = _readMeta(raw);
        if (sequence == null) {
          unreadable.add('$key');
        } else {
          lastSequence = sequence;
        }
        continue;
      }
      try {
        jobs['$key'] = _decode(raw);
      } catch (_) {
        unreadable.add('$key');
      }
    }
    // La secuencia no retrocede nunca: si los metadatos faltan o se perdieron
    // con un rescate, vale la más alta que se vea.
    for (final job in jobs.values) {
      if (job.sequence > lastSequence) lastSequence = job.sequence;
    }
    if (unreadable.isNotEmpty) {
      logger.warn(
        'Job store entries could not be read: left in place',
        ctx: {'event': 'job_store_unreadable', 'keys': unreadable},
      );
    }
    return HiveJobStore._(
      box,
      jobs,
      lastSequence,
      List.unmodifiable(unreadable),
    );
  }

  final Box<String> _box;
  final Map<String, SyncJob> _jobs;
  int _lastSequence;

  /// Las claves de las entradas que no se pudieron leer al abrir. Siguen en el
  /// box, sin tocar; el almacén no las usa.
  final List<String> unreadableKeys;

  Future<void> _tail = Future<void>.value();

  /// Cierra el box. Después no se puede usar el almacén.
  Future<void> close() => _box.close();

  // --- encolar y leer -------------------------------------------------------

  @override
  Future<SyncJob> enqueue(NewJob job) async => (await enqueueAll([job])).single;

  @override
  Future<List<SyncJob>> enqueueAll(List<NewJob> jobs) => _locked(() async {
    // Se valida todo antes de escribir nada: el lote entra entero o no entra.
    final planned = <String, NewJob>{};
    for (final job in jobs) {
      _validate(job);
      if (_jobs.containsKey(job.id) || planned.containsKey(job.id)) continue;
      for (final dep in job.dependsOn) {
        if (!_jobs.containsKey(dep) && !planned.containsKey(dep)) {
          throw SyncStoreError(
            SyncStoreErrorKind.unknownDependency,
            '${job.id} depende de $dep, que no existe',
          );
        }
      }
      planned[job.id] = job;
    }
    var sequence = _lastSequence;
    final created = <String, SyncJob>{};
    for (final job in planned.values) {
      sequence++;
      created[job.id] = _fresh(
        SyncJob(
          id: job.id,
          type: job.type,
          lane: job.lane,
          ownerId: job.ownerId,
          sequence: sequence,
          createdAt: job.createdAt,
          dependsOn: job.dependsOn,
          group: job.group,
          payload: job.payload,
        ),
      );
    }
    if (created.isNotEmpty) await _commit(put: created, lastSequence: sequence);
    return [
      for (final job in jobs) _fresh(_jobs[job.id]!),
    ];
  });

  @override
  Future<SyncJob?> get(String id) => _locked(() async {
    final job = _jobs[id];
    return job == null ? null : _fresh(job);
  });

  @override
  Future<List<SyncJob>> list({
    JobState? state,
    String? ownerId,
    String? group,
    JobLane? lane,
  }) => _locked(() async => [
    for (final job in _sorted())
      if ((state == null || job.state == state) &&
          (ownerId == null || job.ownerId == ownerId) &&
          (group == null || job.group == group) &&
          (lane == null || job.lane == lane))
        _fresh(job),
  ]);

  // --- tomar y resolver -----------------------------------------------------

  @override
  Future<List<SyncJob>> claimReady({
    required String ownerId,
    required DateTime now,
    JobLane? lane,
    int limit = 1,
    bool ignoreWaits = false,
    Set<String> exceptIds = const {},
  }) => _locked(() async {
    final claimed = <String, SyncJob>{};
    for (final job in _sorted()) {
      if (claimed.length >= limit) break;
      if (exceptIds.contains(job.id)) continue;
      if (!_isReady(job, ownerId, now, lane, ignoreWaits: ignoreWaits)) {
        continue;
      }
      claimed[job.id] = job.copyWith(
        state: JobState.inFlight,
        inFlightSince: now,
      );
    }
    if (claimed.isNotEmpty) await _commit(put: claimed);
    return [for (final job in claimed.values) _fresh(job)];
  });

  @override
  Future<SyncJob> markDone(
    String id, {
    required DateTime at,
    Map<String, Object?>? result,
  }) => _locked(() async {
    final job = _inFlight(id, 'confirmarlo');
    final updated = job.copyWith(
      state: JobState.done,
      finishedAt: at,
      result: result,
      clearInFlightSince: true,
      clearNextAttemptAt: true,
      clearLastError: true,
    );
    return _put(updated);
  });

  @override
  Future<SyncJob> markPending(
    String id, {
    DateTime? nextAttemptAt,
    JobError? error,
    bool countAttempt = true,
  }) => _locked(() async {
    final job = _inFlight(id, 'devolverlo a pendiente');
    final updated = job.copyWith(
      state: JobState.pending,
      attempts: job.attempts + (countAttempt ? 1 : 0),
      nextAttemptAt: nextAttemptAt,
      clearNextAttemptAt: nextAttemptAt == null,
      lastError: error,
      clearInFlightSince: true,
    );
    return _put(updated);
  });

  @override
  Future<SyncJob> markInvalid(String id, {required JobError error}) =>
      _locked(() async {
        final job = _inFlight(id, 'marcarlo inválido');
        final updated = job.copyWith(
          state: JobState.invalid,
          lastError: error,
          clearInFlightSince: true,
          clearNextAttemptAt: true,
        );
        return _put(updated);
      });

  @override
  Future<SyncJob> requeue(String id) => _locked(() async {
    final job = _existing(id);
    if (job.state != JobState.invalid) {
      throw SyncStoreError(
        SyncStoreErrorKind.invalidTransition,
        '$id está ${job.state.wireName}: solo un inválido se reintenta',
      );
    }
    final updated = job.copyWith(
      state: JobState.pending,
      attempts: 0,
      clearLastError: true,
      clearNextAttemptAt: true,
    );
    return _put(updated);
  });

  // --- descartar, rescatar, acortar y purgar --------------------------------

  @override
  Future<List<String>> discard(String id) => _locked(() async {
    if (!_jobs.containsKey(id)) return const <String>[];
    final doomed = {id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final job in _jobs.values) {
        if (!doomed.contains(job.id) && job.dependsOn.any(doomed.contains)) {
          doomed.add(job.id);
          grew = true;
        }
      }
    }
    final busy = doomed.where((d) => _jobs[d]!.state == JobState.inFlight);
    if (busy.isNotEmpty) {
      throw SyncStoreError(
        SyncStoreErrorKind.invalidTransition,
        'no se puede descartar $id: ${busy.first} está en vuelo',
      );
    }
    final removed = [
      for (final job in _sorted())
        if (doomed.contains(job.id)) job.id,
    ];
    await _commit(remove: removed);
    return removed;
  });

  @override
  Future<int> recoverInFlight({required DateTime now, Duration? olderThan}) =>
      _locked(() async {
        final recovered = <String, SyncJob>{};
        for (final job in _sorted()) {
          if (job.state != JobState.inFlight) continue;
          final since = job.inFlightSince;
          final stale =
              olderThan == null ||
              since == null ||
              now.difference(since) > olderThan;
          if (!stale) continue;
          recovered[job.id] = job.copyWith(
            state: JobState.pending,
            clearInFlightSince: true,
          );
        }
        if (recovered.isNotEmpty) await _commit(put: recovered);
        return recovered.length;
      });

  @override
  Future<int> clampWaits({required DateTime now, required Duration atMost}) =>
      _locked(() async {
        final limit = now.add(atMost);
        final clamped = <String, SyncJob>{};
        for (final job in _sorted()) {
          final next = job.nextAttemptAt;
          if (job.state != JobState.pending || next == null) continue;
          if (!next.isAfter(limit)) continue;
          clamped[job.id] = job.copyWith(nextAttemptAt: limit);
        }
        if (clamped.isNotEmpty) await _commit(put: clamped);
        return clamped.length;
      });

  @override
  Future<int> purgeDone({
    required DateTime before,
    Set<String> keep = const {},
  }) => _locked(() async {
    final awaited = {
      for (final job in _jobs.values)
        if (job.state != JobState.done) ...job.dependsOn,
    };
    final old = [
      for (final job in _sorted())
        if (job.state == JobState.done &&
            job.finishedAt != null &&
            job.finishedAt!.isBefore(before) &&
            !awaited.contains(job.id) &&
            !keep.contains(job.id))
          job.id,
    ];
    if (old.isNotEmpty) await _commit(remove: old);
    return old.length;
  });

  // --- internos -------------------------------------------------------------

  /// Corre [body] cuando terminaron las operaciones anteriores: dos llamadas
  /// seguidas sin esperar nunca se entrelazan.
  Future<T> _locked<T>(Future<T> Function() body) {
    final done = Completer<T>();
    final previous = _tail;
    _tail = done.future.then<void>((_) {}, onError: (Object _) {});
    previous.then((_) async {
      try {
        done.complete(await body());
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  /// Escribe [put] (con la secuencia nueva, si cambió) o borra [remove], en una
  /// sola escritura al box, y recién después actualiza la memoria.
  Future<void> _commit({
    Map<String, SyncJob> put = const {},
    List<String> remove = const [],
    int? lastSequence,
  }) async {
    if (put.isNotEmpty) {
      await _box.putAll({
        for (final entry in put.entries) entry.key: _encode(entry.value),
        if (lastSequence != null)
          kJobStoreMetaKey: jsonEncode({'lastSequence': lastSequence}),
      });
    } else if (remove.isNotEmpty) {
      await _box.deleteAll(remove);
    }
    await _box.flush();
    _jobs.addAll(put);
    remove.forEach(_jobs.remove);
    if (lastSequence != null) _lastSequence = lastSequence;
  }

  Future<SyncJob> _put(SyncJob updated) async {
    final stored = _fresh(updated);
    await _commit(put: {stored.id: stored});
    return _fresh(stored);
  }

  List<SyncJob> _sorted() =>
      _jobs.values.toList()..sort((a, b) => a.sequence.compareTo(b.sequence));

  bool _isReady(
    SyncJob job,
    String ownerId,
    DateTime now,
    JobLane? lane, {
    bool ignoreWaits = false,
  }) {
    if (job.state != JobState.pending || job.ownerId != ownerId) return false;
    if (lane != null && job.lane != lane) return false;
    final next = job.nextAttemptAt;
    if (!ignoreWaits && next != null && next.isAfter(now)) return false;
    return job.dependsOn.every((d) => _jobs[d]?.state == JobState.done);
  }

  SyncJob _existing(String id) {
    final job = _jobs[id];
    if (job == null) {
      throw SyncStoreError(SyncStoreErrorKind.notFound, 'no existe $id');
    }
    return job;
  }

  SyncJob _inFlight(String id, String action) {
    final job = _existing(id);
    if (job.state != JobState.inFlight) {
      throw SyncStoreError(
        SyncStoreErrorKind.invalidTransition,
        'no se puede $action: $id está ${job.state.wireName}',
      );
    }
    return job;
  }

  void _validate(NewJob job) {
    if (job.id.isEmpty || job.ownerId.isEmpty) {
      throw const SyncStoreError(
        SyncStoreErrorKind.invalidJob,
        'el id y el dueño no pueden estar vacíos',
      );
    }
    // Hive solo admite claves de texto ASCII de hasta 255 caracteres.
    if (job.id.length > 255 || job.id.codeUnits.any((c) => c > 127)) {
      throw SyncStoreError(
        SyncStoreErrorKind.invalidJob,
        'el id ${job.id} no sirve como clave: ASCII y hasta 255 caracteres',
      );
    }
    if (job.id == kJobStoreMetaKey || unreadableKeys.contains(job.id)) {
      throw SyncStoreError(
        SyncStoreErrorKind.invalidJob,
        'el id ${job.id} está reservado o lo ocupa una entrada ilegible',
      );
    }
    if (job.dependsOn.contains(job.id)) {
      throw SyncStoreError(
        SyncStoreErrorKind.invalidJob,
        '${job.id} no puede depender de sí mismo',
      );
    }
    if (job.dependsOn.toSet().length != job.dependsOn.length) {
      throw SyncStoreError(
        SyncStoreErrorKind.invalidJob,
        '${job.id} repite una dependencia',
      );
    }
    try {
      jsonEncode(job.payload);
    } on JsonUnsupportedObjectError catch (e) {
      throw SyncStoreError(
        SyncStoreErrorKind.invalidJob,
        'el payload de ${job.id} no es JSON: $e',
      );
    }
  }

  static String _encode(SyncJob job) => jsonEncode(job.toJson());

  static SyncJob _decode(Object? raw) {
    if (raw is! String) throw const FormatException('no es texto');
    final json = jsonDecode(raw);
    if (json is! Map) throw const FormatException('no es un objeto JSON');
    return SyncJob.fromJson(json.cast<String, Object?>());
  }

  static int? _readMeta(Object? raw) {
    try {
      if (raw is! String) return null;
      final json = jsonDecode(raw);
      final value = json is Map ? json['lastSequence'] : null;
      return value is int && value >= 0 ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// Una copia independiente: lo que se guarda y lo que se entrega no
  /// comparten memoria con quien lo encoló ni con quien lo lee.
  static SyncJob _fresh(SyncJob job) => _decode(_encode(job));
}
