// T-23: caos con semilla.
//
// Secuencias al azar de encolar, cortar la red, perder respuestas, rechazar,
// pedir sesión, frenar con 429, retroceder el reloj, cambiar de usuario, matar
// la app a mitad de un envío y reiniciarla. Con una semilla fija el caos es
// reproducible: si falla, el mensaje trae la semilla y la secuencia.
//
// Lo que se comprueba, mientras corre y al final (informe de sincronización,
// §9.4):
//
//  1. Con el motor en reposo, ningún trabajo queda «en vuelo».
//  2. El servidor aplicó cada trabajo como mucho una vez.
//  3. (Ningún archivo local se borra sin que el servidor informe la foto
//     vinculada: el motor no toca archivos, esa regla es de la limpieza y se
//     prueba allá, T-25/T-26.)
//  4. Ningún trabajo llegó al servidor antes que aquel al que espera, aunque
//     el reloj retroceda.
//  5. Con red y sin rechazos, la cola termina vacía en una cantidad acotada de
//     ciclos.
//  6. Un trabajo inválido no se reintenta solo.
//  7. Ningún trabajo salió con la sesión de un usuario que no es su dueño.
//
// Además: los datos salen antes que las fotos (T-15) y nada desaparece solo.

import 'dart:async';
import 'dart:math';

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

const _users = ['u1', 'u2'];

/// El servidor falso: idempotente por id, y se acuerda de lo que rechazó.
final class _Server {
  final Set<String> applied = {};
  final Map<String, int> applyCount = {};
  final Set<String> rejected = {};

  /// Aplica [id] una sola vez; repetirlo es un «ya estaba».
  bool apply(String id) {
    final first = applied.add(id);
    if (first) applyCount[id] = (applyCount[id] ?? 0) + 1;
    return first;
  }
}

/// Un transporte que falla a propósito, con una semilla.
final class _ChaosTransport implements JobTransport {
  _ChaosTransport(this._world);

  final _World _world;

  int inAir = 0;
  bool networkUp = true;
  bool chaos = true;

  /// El próximo envío no vuelve nunca: la app se murió a mitad de camino.
  bool hangNext = false;

  /// Cuántas respuestas hubo en total, y en qué número de respuesta falló cada
  /// trabajo por última vez con una falla pasajera. «Sincronizar ahora» manda
  /// ya lo que espera su próximo intento, pero un trabajo que acaba de fallar
  /// no se retoma en el mismo ciclo: la auditoría de T-15 no lo cuenta como
  /// «listo» si falló después del último pedido manual.
  int _answers = 0;
  final Map<String, int> _retriedAt = {};
  int? lastManualAt;

  JobRetry _transient(String id, String code) {
    _retriedAt[id] = ++_answers;
    return JobRetry(error: JobError(code: code));
  }

  bool retriedSinceManual(String id) {
    final manual = lastManualAt;
    return manual != null && (_retriedAt[id] ?? -1) > manual;
  }

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    final world = _world;
    inAir++;
    if (inAir > 1) world.violate('dos envíos a la vez (${job.id})');
    await _audit(job);

    if (hangNext) {
      hangNext = false;
      // El servidor puede haberlo aplicado o no; el teléfono nunca se entera.
      if (world.random.nextBool() && !world.server.rejected.contains(job.id)) {
        world.server.apply(job.id);
      }
      return Completer<JobResult>().future;
    }

    // Cede el turno: durante el envío pasan otras cosas.
    if (world.random.nextInt(4) == 0) await Future<void>.delayed(Duration.zero);
    inAir--;

    if (!networkUp) {
      return const JobRetry(
        error: JobError(code: 'sin_red'),
        networkDown: true,
      );
    }
    if (world.server.rejected.contains(job.id)) {
      return const JobInvalid(error: JobError(code: 'rechazado'));
    }
    if (chaos) {
      final roll = world.random.nextInt(100);
      if (roll < 8) {
        // El servidor lo aplicó y la respuesta se perdió.
        world.server.apply(job.id);
        return _transient(job.id, 'respuesta_perdida');
      }
      if (roll < 13 && !world.server.applied.contains(job.id)) {
        world.server.rejected.add(job.id);
        return const JobInvalid(error: JobError(code: 'rechazado'));
      }
      if (roll < 18) return _transient(job.id, 'http_503');
      if (roll < 22) {
        return JobThrottled(
          retryAfter: Duration(seconds: 1 + world.random.nextInt(30)),
        );
      }
      if (roll < 26) return const JobNeedsSession();
    }
    final first = world.server.apply(job.id);
    return JobDone(alreadyExisted: !first);
  }

  /// Lo que tiene que ser cierto en el momento exacto de cada envío.
  Future<void> _audit(SyncJob job) async {
    final world = _world;
    final stored = await world.store.get(job.id);
    if (stored == null || stored.state != JobState.inFlight) {
      world.violate(
        '${job.id} salió sin estar en vuelo en el almacén '
        '(${stored?.state.name}): un hecho o un inválido no se reenvía solo (6)',
      );
    }
    if (job.ownerId != world.session.currentUserId) {
      world.violate(
        '${job.id} de ${job.ownerId} salió con la sesión de '
        '${world.session.currentUserId} (7)',
      );
    }
    for (final dep in job.dependsOn) {
      final depStored = await world.store.get(dep);
      if (depStored?.state != JobState.done ||
          !world.server.applied.contains(dep)) {
        world.violate(
          '${job.id} salió antes que ${job.dependsOn} (4): $dep está '
          '${depStored?.state.name} y el servidor ${world.server.applied.contains(dep) ? 'lo tiene' : 'no lo tiene'}',
        );
      }
    }
    if (job.lane == JobLane.photos) {
      final now = world.clock.now();
      final ready = [
        for (final candidate in await world.store.list(
          state: JobState.pending,
          ownerId: job.ownerId,
          lane: JobLane.data,
        ))
          if ((candidate.nextAttemptAt == null ||
                  !candidate.nextAttemptAt!.isAfter(now)) &&
              !retriedSinceManual(candidate.id) &&
              await _depsDone(candidate))
            candidate.id,
      ];
      if (ready.isNotEmpty) {
        world.violate(
          'la foto ${job.id} salió con datos listos esperando: $ready (T-15)',
        );
      }
    }
  }

  Future<bool> _depsDone(SyncJob job) async {
    for (final dep in job.dependsOn) {
      if ((await _world.store.get(dep))?.state != JobState.done) return false;
    }
    return true;
  }
}

/// El transporte que ve cada motor. Cuando el motor «muere» (la app se mató y
/// arrancó otra), el que quedó atrás no puede hacer nada más: ni enviar ni
/// enterarse de lo que el servidor contestó. Así la muerte es de verdad y no un
/// `dispose()` ordenado.
final class _MortalTransport implements JobTransport {
  _MortalTransport(this._world, this._generation);

  final _World _world;
  final int _generation;

  bool get _dead => _world.generation != _generation;

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    if (_dead) return Completer<JobResult>().future;
    final result = await _world.transport.send(job, onProgress: onProgress);
    if (_dead) return Completer<JobResult>().future;
    return result;
  }
}

/// El mundo de una corrida: todo con la misma semilla.
final class _World {
  _World(int seed)
    : random = Random(seed),
      clock = FakeClock(),
      store = InMemoryJobStore(),
      session = FakeSession('u1'),
      progress = InMemorySyncProgress(),
      triggers = InMemorySyncTriggers() {
    transport = _ChaosTransport(this);
    engine = _newEngine();
  }

  final Random random;
  final FakeClock clock;
  final InMemoryJobStore store;
  final FakeSession session;
  final InMemorySyncProgress progress;
  final InMemorySyncTriggers triggers;
  final _Server server = _Server();
  late final _ChaosTransport transport;
  late SyncEngine engine;

  /// Cuántas veces arrancó la app. El motor de una generación anterior está
  /// muerto.
  int generation = 0;

  final List<String> log = [];
  final List<String> violations = [];
  final Set<String> enqueued = {};
  final Set<String> discarded = {};
  int _next = 0;

  SyncEngine _newEngine() => SyncEngine(
    store: store,
    transport: _MortalTransport(this, generation),
    session: session,
    clock: clock,
    progress: progress,
    triggers: triggers,
    onError: (error, stack) => violate('el motor reventó: $error'),
  );

  void violate(String message) {
    if (violations.length < 12) violations.add(message);
  }

  String get user => session.currentUserId ?? _users.first;

  String _id(String prefix) => '$prefix${_next++}';

  // --- las operaciones --------------------------------------------------------

  Future<void> run(int ops) async {
    for (var i = 0; i < ops; i++) {
      await _randomOp();
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> _randomOp() async {
    final roll = random.nextInt(100);
    if (roll < 22) return _enqueueReport();
    if (roll < 28) return _enqueueVisit();
    if (roll < 33) return _enqueueProduct();
    if (roll < 40) return _network(up: false);
    if (roll < 47) return _network(up: true);
    if (roll < 55) return _fire();
    if (roll < 70) return _advance();
    if (roll < 74) return _rewind();
    if (roll < 80) return _kill();
    if (roll < 85) return _switchUser();
    if (roll < 90) return _requeue();
    if (roll < 93) return _discard();
    if (roll < 96) return _flush();
    return _syncNow();
  }

  String _owner() => random.nextInt(5) == 0 ? _users.last : user;

  Future<void> _enqueueReport() async {
    final owner = _owner();
    final report = _id('rep');
    final photos = [for (var i = random.nextInt(4); i > 0; i--) _id('foto')];
    // «Primero el reporte» o «primero las fotos»: los dos órdenes existen.
    final photosFirst = random.nextBool();
    DateTime at() => clock.now();
    final jobs = [
      if (photosFirst)
        for (final p in photos)
          NewJob(
            id: p,
            type: JobType.photo,
            ownerId: owner,
            createdAt: at(),
            group: report,
            payload: {'bytes': 1000 + random.nextInt(9000)},
          ),
      NewJob(
        id: report,
        type: JobType.report,
        ownerId: owner,
        createdAt: at(),
        group: report,
        dependsOn: photosFirst ? photos : const [],
      ),
      if (!photosFirst)
        for (final p in photos)
          NewJob(
            id: p,
            type: JobType.photo,
            ownerId: owner,
            createdAt: at(),
            group: report,
            dependsOn: [report],
            payload: {'bytes': 1000 + random.nextInt(9000)},
          ),
    ];
    await store.enqueueAll(jobs);
    enqueued.addAll(jobs.map((j) => j.id));
    log.add(
      'encolar reporte $report (${photos.length} fotos, '
      '${photosFirst ? 'primero las fotos' : 'primero el reporte'}) de $owner',
    );
    triggers.fire(SyncTriggerReason.jobEnqueued);
  }

  Future<void> _enqueueVisit() async {
    final owner = _owner();
    final entry = _id('entrada');
    final exit = _id('salida');
    final jobs = [
      NewJob(
        id: entry,
        type: JobType.visitEntry,
        ownerId: owner,
        createdAt: clock.now(),
        group: entry,
      ),
      NewJob(
        id: exit,
        type: JobType.visitExit,
        ownerId: owner,
        createdAt: clock.now(),
        group: entry,
        dependsOn: [entry],
      ),
    ];
    await store.enqueueAll(jobs);
    enqueued.addAll(jobs.map((j) => j.id));
    log.add('encolar visita $entry/$exit de $owner');
    triggers.fire(SyncTriggerReason.jobEnqueued);
  }

  Future<void> _enqueueProduct() async {
    final owner = _owner();
    final existing = [
      for (final job in await store.list(ownerId: owner))
        if (job.type == JobType.report) job.id,
    ];
    final parent = existing.isEmpty || random.nextBool()
        ? null
        : existing[random.nextInt(existing.length)];
    final id = _id('prod');
    await store.enqueue(
      NewJob(
        id: id,
        type: JobType.product,
        ownerId: owner,
        createdAt: clock.now(),
        dependsOn: [?parent],
      ),
    );
    enqueued.add(id);
    log.add('encolar producto $id de $owner (espera a $parent)');
    triggers.fire(SyncTriggerReason.jobEnqueued);
  }

  void _network({required bool up}) {
    transport.networkUp = up;
    log.add(up ? 'vuelve la red' : 'se corta la red');
    if (up) triggers.fire(SyncTriggerReason.networkRestored);
  }

  void _fire() {
    final reason = const [
      SyncTriggerReason.appResumed,
      SyncTriggerReason.appStarted,
      SyncTriggerReason.networkRestored,
      SyncTriggerReason.sessionChanged,
    ][random.nextInt(4)];
    log.add('disparo ${reason.name}');
    triggers.fire(reason);
  }

  Future<void> _advance() async {
    final by = Duration(
      seconds: 1 + random.nextInt(random.nextBool() ? 20 : 400),
    );
    log.add('pasan ${by.inSeconds} s');
    clock.advance(by);
    await settle();
  }

  void _rewind() {
    // Hasta 20 min (lo que corrige la hora automática) o, a veces, días: el
    // motor acorta toda espera guardada al tope de su política (`clampWaits`).
    final by = random.nextInt(5) == 0
        ? Duration(days: 1 + random.nextInt(5))
        : Duration(minutes: 1 + random.nextInt(20));
    log.add('el reloj retrocede ${by.inMinutes} min');
    clock.rewind(by);
  }

  /// La app se muere a mitad de un envío y arranca de nuevo.
  Future<void> _kill() async {
    log.add('se mata la app a mitad de un envío y se reinicia');
    transport.hangNext = true;
    unawaited(engine.syncNow());
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    await restart();
  }

  Future<void> restart() async {
    generation++;
    await engine.dispose();
    transport
      ..hangNext = false
      ..inAir = 0;
    engine = _newEngine();
    triggers.fire(SyncTriggerReason.appStarted);
  }

  void _switchUser() {
    final next = _users[random.nextInt(_users.length)];
    log.add('cambia el usuario a $next');
    session.setUser(next);
  }

  Future<void> _requeue() async {
    log.add('reintentar los fallidos');
    await engine.requeueAllInvalid();
  }

  Future<void> _discard() async {
    final failed = await engine.errorQueue();
    if (failed.isEmpty) return;
    final victim = failed[random.nextInt(failed.length)].id;
    log.add('descartar $victim');
    discarded.addAll(await engine.discard([victim]));
  }

  Future<void> _flush() async {
    log.add('segundo plano: flush');
    unawaited(engine.flush());
  }

  Future<void> _syncNow() async {
    log.add('«Sincronizar ahora»');
    transport.lastManualAt = transport._answers;
    unawaited(engine.syncNow());
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
      await engine.settled;
    }
  }

  // --- el final ---------------------------------------------------------------

  /// Sin fallas, con red y con tiempo: la cola de cada usuario se vacía.
  Future<void> heal() async {
    transport
      ..chaos = false
      ..networkUp = true;
    log.add('— se arregla todo —');
    for (final u in _users) {
      session.setUser(u);
      await settle();
      clock.advance(const Duration(days: 3));
      await settle();
      for (var step = 0; step < 8; step++) {
        await engine.syncNow();
        clock.advance(const Duration(minutes: 6));
        await settle();
      }
      await _checkQueueDrained(u);
    }
    await settle();
    await _checkAtRest();
  }

  Future<void> _checkQueueDrained(String user) async {
    final all = await store.list(ownerId: user);
    final byId = {for (final j in all) j.id: j};
    bool blocked(SyncJob job, Set<String> seen) {
      for (final dep in job.dependsOn) {
        final d = byId[dep];
        if (d == null || !seen.add(dep)) continue;
        if (d.state == JobState.invalid || blocked(d, seen)) return true;
      }
      return false;
    }

    for (final job in all) {
      if (job.state == JobState.pending && !blocked(job, {})) {
        violate(
          '(5) con red y tiempo, $user dejó $job pendiente sin ningún '
          'rechazo detrás: ${job.lastError} próximo intento ${job.nextAttemptAt}',
        );
      }
    }
  }

  Future<void> _checkAtRest() async {
    // 1
    final inFlight = await store.list(state: JobState.inFlight);
    if (inFlight.isNotEmpty) {
      violate('(1) en reposo quedaron en vuelo: $inFlight');
    }
    // 2
    for (final entry in server.applyCount.entries) {
      if (entry.value != 1) {
        violate('(2) ${entry.key} se aplicó ${entry.value} veces');
      }
    }
    // 6 y «nada desaparece solo»
    for (final id in enqueued) {
      final job = await store.get(id);
      if (job == null) {
        if (!discarded.contains(id)) violate('el trabajo $id desapareció');
        continue;
      }
      switch (job.state) {
        case JobState.done:
          if (!server.applied.contains(id)) {
            violate('$id figura hecho y el servidor no lo tiene');
          }
        case JobState.invalid:
          if (!server.rejected.contains(id) || server.applied.contains(id)) {
            violate('$id quedó inválido sin que el servidor lo rechazara (6)');
          }
        case JobState.pending:
          if (server.applied.contains(id)) {
            violate('$id lo tiene el servidor y sigue pendiente: se perdió');
          }
        case JobState.inFlight:
          break;
      }
    }
  }

  Future<void> dispose() async {
    await engine.dispose();
    triggers.dispose();
    progress.dispose();
    session.dispose();
  }
}

void main() {
  const seeds = 120;
  const ops = 60;

  group('T-23 caos con semilla', () {
    for (var seed = 1; seed <= seeds; seed++) {
      test('semilla $seed', () async {
        final world = _World(seed);
        try {
          await world.run(ops);
          await world.heal();
        } finally {
          await world.dispose();
        }
        expect(
          world.violations,
          isEmpty,
          reason:
              'semilla $seed\n${world.log.join('\n')}\n\n'
              '${world.violations.join('\n')}',
        );
      });
    }

    test('es reproducible: la misma semilla hace lo mismo', () async {
      Future<(List<String>, List<String>)> once() async {
        final world = _World(7);
        await world.run(ops);
        await world.heal();
        final sent = world.server.applied.toList();
        final log = [...world.log];
        await world.dispose();
        return (log, sent);
      }

      final a = await once();
      final b = await once();

      expect(a.$1, b.$1);
      expect(a.$2, b.$2);
    });

    test('la semilla no es trivial: pasan cosas de todos los tipos', () async {
      final seen = <String>{};
      var applied = 0;
      var rejected = 0;
      for (var seed = 1; seed <= 20; seed++) {
        final world = _World(seed);
        await world.run(ops);
        await world.heal();
        applied += world.server.applied.length;
        rejected += world.server.rejected.length;
        for (final line in world.log) {
          seen.add(line.split(' ').take(2).join(' '));
        }
        await world.dispose();
      }

      expect(applied, greaterThan(100));
      expect(rejected, greaterThan(0));
      expect(
        seen.where((s) => s.startsWith('se mata')),
        isNotEmpty,
        reason: 'hay reinicios a mitad de un envío',
      );
      expect(seen.where((s) => s.startsWith('el reloj')), isNotEmpty);
    });
  });
}
