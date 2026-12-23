import 'dart:convert';

import '../internal/json.dart';
import '../model/job.dart';
import '../ports/job_store.dart';

/// [JobStore] en memoria, para tests. Pasa `runJobStoreContract`.
///
/// Guarda copias (por JSON) de lo que entra y devuelve copias de lo que sale,
/// igual que un almacén persistente: mutar un payload ya entregado no cambia lo
/// guardado.
final class InMemoryJobStore implements JobStore {
  final Map<String, SyncJob> _jobs = {};
  int _lastSequence = 0;

  @override
  Future<SyncJob> enqueue(NewJob job) async => (await enqueueAll([job])).single;

  @override
  Future<List<SyncJob>> enqueueAll(List<NewJob> jobs) async {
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
    for (final job in planned.values) {
      _lastSequence++;
      _jobs[job.id] = _fresh(
        SyncJob(
          id: job.id,
          type: job.type,
          lane: job.lane,
          ownerId: job.ownerId,
          sequence: _lastSequence,
          createdAt: job.createdAt,
          dependsOn: job.dependsOn,
          group: job.group,
          payload: copyJsonMap(job.payload),
        ),
      );
    }
    return [for (final job in jobs) _out(_jobs[job.id]!)];
  }

  @override
  Future<SyncJob?> get(String id) async {
    final job = _jobs[id];
    return job == null ? null : _out(job);
  }

  @override
  Future<List<SyncJob>> list({
    JobState? state,
    String? ownerId,
    String? group,
    JobLane? lane,
  }) async =>
      [
        for (final job in _sorted())
          if ((state == null || job.state == state) &&
              (ownerId == null || job.ownerId == ownerId) &&
              (group == null || job.group == group) &&
              (lane == null || job.lane == lane))
            _out(job),
      ];

  @override
  Future<List<SyncJob>> claimReady({
    required String ownerId,
    required DateTime now,
    JobLane? lane,
    int limit = 1,
    bool ignoreWaits = false,
    Set<String> exceptIds = const {},
  }) async {
    final claimed = <SyncJob>[];
    for (final job in _sorted()) {
      if (claimed.length >= limit) break;
      if (exceptIds.contains(job.id)) continue;
      if (!_isReady(job, ownerId, now, lane, ignoreWaits: ignoreWaits)) {
        continue;
      }
      final updated = job.copyWith(
        state: JobState.inFlight,
        inFlightSince: now,
      );
      _jobs[job.id] = updated;
      claimed.add(_out(updated));
    }
    return claimed;
  }

  @override
  Future<SyncJob> markDone(
    String id, {
    required DateTime at,
    Map<String, Object?>? result,
  }) async {
    final job = _inFlight(id, 'confirmarlo');
    final updated = job.copyWith(
      state: JobState.done,
      finishedAt: at,
      result: result == null ? null : copyJsonMap(result),
      clearInFlightSince: true,
      clearNextAttemptAt: true,
      clearLastError: true,
    );
    _jobs[id] = updated;
    return _out(updated);
  }

  @override
  Future<SyncJob> markPending(
    String id, {
    DateTime? nextAttemptAt,
    JobError? error,
    bool countAttempt = true,
  }) async {
    final job = _inFlight(id, 'devolverlo a pendiente');
    final updated = job.copyWith(
      state: JobState.pending,
      attempts: job.attempts + (countAttempt ? 1 : 0),
      nextAttemptAt: nextAttemptAt,
      clearNextAttemptAt: nextAttemptAt == null,
      lastError: error,
      clearInFlightSince: true,
    );
    _jobs[id] = updated;
    return _out(updated);
  }

  @override
  Future<SyncJob> markInvalid(String id, {required JobError error}) async {
    final job = _inFlight(id, 'marcarlo inválido');
    final updated = job.copyWith(
      state: JobState.invalid,
      lastError: error,
      clearInFlightSince: true,
      clearNextAttemptAt: true,
    );
    _jobs[id] = updated;
    return _out(updated);
  }

  @override
  Future<SyncJob> requeue(String id) async {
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
    _jobs[id] = updated;
    return _out(updated);
  }

  @override
  Future<List<String>> discard(String id) async {
    if (!_jobs.containsKey(id)) return const [];
    final doomed = {id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final job in _jobs.values) {
        if (!doomed.contains(job.id) &&
            job.dependsOn.any(doomed.contains)) {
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
    removed.forEach(_jobs.remove);
    return removed;
  }

  @override
  Future<int> recoverInFlight({
    required DateTime now,
    Duration? olderThan,
  }) async {
    var count = 0;
    for (final job in _sorted()) {
      if (job.state != JobState.inFlight) continue;
      final since = job.inFlightSince;
      final stale = olderThan == null ||
          since == null ||
          now.difference(since) > olderThan;
      if (!stale) continue;
      _jobs[job.id] = job.copyWith(
        state: JobState.pending,
        clearInFlightSince: true,
      );
      count++;
    }
    return count;
  }

  @override
  Future<int> clampWaits({
    required DateTime now,
    required Duration atMost,
  }) async {
    final limit = now.add(atMost);
    var count = 0;
    for (final job in _sorted()) {
      final next = job.nextAttemptAt;
      if (job.state != JobState.pending || next == null) continue;
      if (!next.isAfter(limit)) continue;
      _jobs[job.id] = job.copyWith(nextAttemptAt: limit);
      count++;
    }
    return count;
  }

  @override
  Future<int> purgeDone({
    required DateTime before,
    Set<String> keep = const {},
  }) async {
    final awaited = {
      for (final job in _jobs.values)
        if (job.state != JobState.done) ...job.dependsOn,
    };
    final old = [
      for (final job in _jobs.values)
        if (job.state == JobState.done &&
            job.finishedAt != null &&
            job.finishedAt!.isBefore(before) &&
            !awaited.contains(job.id) &&
            !keep.contains(job.id))
          job.id,
    ];
    old.forEach(_jobs.remove);
    return old.length;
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

  /// Una copia independiente, como la que devolvería un disco.
  SyncJob _fresh(SyncJob job) => SyncJob.fromJson(
        (jsonDecode(jsonEncode(job.toJson())) as Map).cast<String, Object?>(),
      );

  SyncJob _out(SyncJob job) => _fresh(job);
}
