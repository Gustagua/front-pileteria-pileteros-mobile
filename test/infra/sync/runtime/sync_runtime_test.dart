// test/infra/sync/runtime/sync_runtime_test.dart
//
// SYNC-22 (mobile#65), T-18: abrir la app, volver a primer plano, recuperar la
// red y encolar disparan un ciclo; un ciclo a la vez aunque lleguen varios
// disparadores. El motor se arma con los dobles del paquete y los disparadores
// reales.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_triggers.dart';
import 'package:gpg/infra/sync/runtime/sync_runtime.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _user = 'u1';

class _RecordingLogger extends NullLogger {
  _RecordingLogger();

  final List<String> errors = [];
  final List<String> warnings = [];

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => errors.add('${ctx?['event']}');

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      warnings.add('${ctx?['event']}');
}

/// Cuenta cuántos envíos corren a la vez y deja trabado el primero hasta que
/// el test lo suelte.
final class _GateTransport implements JobTransport {
  final Completer<void> gate = Completer<void>();
  final List<String> sent = [];
  int running = 0;
  int maxRunning = 0;
  bool holdFirst = false;

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    sent.add(job.id);
    running++;
    if (running > maxRunning) maxRunning = running;
    if (holdFirst && sent.length == 1) await gate.future;
    running--;
    return const JobDone();
  }
}

final class _ExplodingTransport implements JobTransport {
  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) =>
      throw StateError('adaptador roto');
}

void main() {
  late InMemoryJobStore store;
  late FakeClock clock;
  late FakeSession session;
  late FakeConnectivity connectivity;
  late _RecordingLogger logger;
  late _GateTransport transport;
  late SyncRuntime runtime;

  SyncRuntime build({JobTransport? withTransport, String? user = _user}) {
    session = FakeSession(user);
    return SyncRuntime(
      store: store,
      transport: withTransport ?? transport,
      session: session,
      connectivity: connectivity,
      triggers: BroadcastSyncTriggers(),
      clock: clock,
      logger: logger,
    );
  }

  Future<void> enqueueRaw(String id, {JobType type = JobType.report}) =>
      store.enqueue(
        NewJob(
          id: id,
          type: type,
          ownerId: _user,
          createdAt: clock.now(),
          payload: {'id': id},
        ),
      );

  /// Deja correr lo que arrancó solo (disparos, ciclos, temporizadores).
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
      await runtime.engine.settled;
    }
  }

  Future<void> advance(Duration by) async {
    clock.advance(by);
    await settle();
  }

  setUp(() {
    store = InMemoryJobStore();
    clock = FakeClock();
    connectivity = FakeConnectivity();
    logger = _RecordingLogger();
    transport = _GateTransport();
    runtime = build();
  });

  tearDown(() async {
    if (transport.holdFirst && !transport.gate.isCompleted) {
      transport.gate.complete();
    }
    await runtime.dispose();
    session.dispose();
    connectivity.dispose();
  });

  group('disparadores (T-18)', () {
    test('abrir la app con sesión dispara un ciclo', () async {
      await enqueueRaw('r1');
      await runtime.start();

      runtime.appStarted();
      await settle();

      expect(transport.sent, ['r1']);
    });

    test('volver a primer plano dispara un ciclo', () async {
      await runtime.start();
      await enqueueRaw('r1');

      runtime.appResumed();
      await settle();

      expect(transport.sent, ['r1']);
    });

    test('recuperar la red dispara un ciclo', () async {
      connectivity.setKind(NetworkKind.none);
      await runtime.start();
      await enqueueRaw('r1');

      connectivity.setKind(NetworkKind.wifi);
      await settle();

      expect(transport.sent, ['r1']);
    });

    test('perder la red no dispara nada', () async {
      await runtime.start();
      await enqueueRaw('r1');

      connectivity.setKind(NetworkKind.none);
      await settle();

      expect(transport.sent, isEmpty);
    });

    test('encolar por el almacén del motor dispara un ciclo a los 2 s', () async {
      await runtime.start();

      await runtime.jobStore.enqueue(
        NewJob(
          id: 'r1',
          type: JobType.report,
          ownerId: _user,
          createdAt: clock.now(),
        ),
      );
      // El puerto entrega el disparo en el turno siguiente.
      await Future<void>.delayed(Duration.zero);
      await advance(const Duration(milliseconds: 1999));
      expect(transport.sent, isEmpty, reason: 'espera para agrupar la ráfaga');

      await advance(const Duration(milliseconds: 1));
      expect(transport.sent, ['r1']);
    });

    test('iniciar sesión dispara un ciclo', () async {
      await enqueueRaw('r1');
      await runtime.start();

      runtime.sessionStarted();
      await settle();

      expect(transport.sent, ['r1']);
    });

    test('pasar a segundo plano saca ya lo que esperaba los 2 s', () async {
      await runtime.start();
      await runtime.jobStore.enqueue(
        NewJob(
          id: 'r1',
          type: JobType.report,
          ownerId: _user,
          createdAt: clock.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(transport.sent, isEmpty);

      await runtime.appPaused();

      expect(transport.sent, ['r1']);
    });

    test('sin sesión el disparo no sube nada y no rompe', () async {
      runtime = build(user: null);
      await enqueueRaw('r1');
      await runtime.start();

      runtime.appStarted();
      await settle();

      expect(transport.sent, isEmpty);
      expect(logger.errors, isEmpty);
    });
  });

  group('un ciclo a la vez', () {
    test('varios disparadores juntos no corren ciclos en paralelo', () async {
      transport.holdFirst = true;
      await enqueueRaw('r1');
      await enqueueRaw('r2');
      await runtime.start();

      runtime
        ..appStarted()
        ..appResumed()
        ..sessionStarted();
      connectivity.setKind(NetworkKind.none);
      connectivity.setKind(NetworkKind.wifi);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(transport.sent, ['r1'], reason: 'r1 trabado, nada en paralelo');
      expect(transport.running, 1);

      transport.gate.complete();
      await settle();

      expect(transport.sent, ['r1', 'r2']);
      expect(transport.maxRunning, 1);
    });

    test('lo que entra durante un ciclo sale en el ciclo que se anotó', () async {
      transport.holdFirst = true;
      await enqueueRaw('r1');
      await runtime.start();
      runtime.appStarted();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(transport.sent, ['r1']);

      await enqueueRaw('r2');
      runtime.appResumed();
      await Future<void>.delayed(Duration.zero);
      expect(transport.sent, ['r1'], reason: 'el disparo se anota, no corre');

      transport.gate.complete();
      await settle();

      expect(transport.sent, ['r1', 'r2']);
      expect(transport.maxRunning, 1);
    });
  });

  group('sin tipos de trabajo y errores', () {
    test('con la cola vacía los disparos no hacen nada ni fallan', () async {
      await runtime.start();

      runtime
        ..appStarted()
        ..appResumed()
        ..sessionStarted();
      await settle();

      expect(transport.sent, isEmpty);
      expect(logger.errors, isEmpty);
      expect((await runtime.engine.progressNow()).pendingJobs, 0);
    });

    test('un adaptador que explota queda en el log y el motor sigue', () async {
      await runtime.dispose();
      session.dispose();
      runtime = build(withTransport: _ExplodingTransport());
      await enqueueRaw('r1');
      await runtime.start();

      runtime.appStarted();
      await settle();

      expect(logger.errors, ['sync_engine_cycle_failed']);
      expect((await store.get('r1'))!.state, JobState.pending);

      runtime.appResumed();
      await settle();
      expect(logger.errors, hasLength(2), reason: 'el motor sigue escuchando');
    });

    test('si la lectura de la red falla, el motor igual arranca', () async {
      await runtime.dispose();
      session.dispose();
      session = FakeSession(_user);
      runtime = SyncRuntime(
        store: store,
        transport: transport,
        session: session,
        connectivity: _BrokenConnectivity(),
        triggers: BroadcastSyncTriggers(),
        clock: clock,
        logger: logger,
      );
      await enqueueRaw('r1');

      await runtime.start();
      runtime.appStarted();
      await settle();

      expect(logger.warnings, ['sync_runtime_network_failed']);
      expect(transport.sent, ['r1']);
    });
  });

  group('apagado', () {
    test('después de dispose nada dispara y nada lanza', () async {
      await runtime.start();
      await runtime.dispose();
      await enqueueRaw('r1');

      runtime
        ..appStarted()
        ..appResumed()
        ..sessionStarted();
      connectivity.setKind(NetworkKind.none);
      connectivity.setKind(NetworkKind.wifi);
      await runtime.appPaused();
      await settle();

      expect(transport.sent, isEmpty);
      expect(logger.errors, isEmpty);
    });

    test('start dos veces no suscribe dos veces a la red', () async {
      connectivity.setKind(NetworkKind.none);
      await runtime.start();
      await runtime.start();
      await enqueueRaw('r1');

      connectivity.setKind(NetworkKind.wifi);
      await settle();

      expect(transport.sent, ['r1']);
    });
  });
}

final class _BrokenConnectivity implements ConnectivityPort {
  @override
  Future<NetworkKind> check() => throw StateError('plugin roto');

  @override
  Stream<NetworkKind> get changes => const Stream.empty();
}
