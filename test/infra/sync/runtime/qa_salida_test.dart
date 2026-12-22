// test/infra/sync/runtime/qa_salida_test.dart
//
// QA de #76 (M-38b): casos límite de salir de la app con el motor real y una
// prórroga de mentira, que no cubre `sync_exit_grace_test.dart`: el aviso de
// vencimiento que llega mientras todavía se pide la prórroga, salir sin red,
// con trabajos esperando su turno, sin sesión, un corte tras otro y un fallo
// del almacén al contar.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/background_grace/background_grace.dart';
import 'package:gpg/infra/sync/background_grace/background_grace_gateway.dart';
import 'package:gpg/infra/sync/background_grace/pending_photos_notice.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_progress.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_triggers.dart';
import 'package:gpg/infra/sync/runtime/sync_runtime.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import '../../../presentation/features/sync/fake_sync_engine.dart'
    show FlakyJobStore;

const _user = 'u1';

class _Gateway implements BackgroundGraceGateway {
  final List<String> calls = [];
  final List<int> endedWith = [];
  final StreamController<BackgroundGraceSignal> _signals =
      StreamController<BackgroundGraceSignal>.broadcast(sync: true);
  Completer<void>? beginGate;

  @override
  Future<bool> begin(PendingPhotosNotice notice) async {
    calls.add('begin');
    if (beginGate != null) await beginGate!.future;
    return true;
  }

  @override
  Future<void> updateNotice(PendingPhotosNotice notice) async =>
      calls.add('update');

  @override
  Future<void> end(PendingPhotosNotice notice) async {
    calls.add('end');
    endedWith.add(notice.remainingPhotos);
  }

  @override
  Stream<BackgroundGraceSignal> get signals => _signals.stream;

  void emit(BackgroundGraceSignal signal) => _signals.add(signal);
}

void main() {
  late InMemoryJobStore store;
  late FakeClock clock;
  late FakeSession session;
  late FakeJobTransport transport;
  late BroadcastSyncProgress progress;
  late _Gateway gateway;
  late BackgroundGrace grace;
  late SyncRuntime runtime;

  Future<void> enqueue(String id, {JobType type = JobType.photo}) =>
      store.enqueue(
        NewJob(
          id: id,
          type: type,
          ownerId: _user,
          createdAt: clock.now(),
          payload: {'id': id},
        ),
      );

  Future<JobState> stateOf(String id) async => (await store.get(id))!.state;

  Future<void> tick() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void build({String? user = _user}) {
    session = FakeSession(user);
    runtime = SyncRuntime(
      store: store,
      transport: transport,
      session: session,
      connectivity: FakeConnectivity(),
      triggers: BroadcastSyncTriggers(),
      progress: progress,
      backgroundGrace: grace,
      clock: clock,
    );
  }

  setUp(() {
    store = InMemoryJobStore();
    clock = FakeClock();
    transport = FakeJobTransport();
    progress = BroadcastSyncProgress();
    gateway = _Gateway();
    grace = BackgroundGrace(gateway: gateway, logger: const NullLogger());
    build();
  });

  tearDown(() async {
    await runtime.dispose();
    await grace.dispose();
    progress.dispose();
    session.dispose();
  });

  test('si el aviso de vencimiento llega mientras todavía se pide la prórroga, '
      'no sale ninguna foto y quedan pendientes', () async {
    await enqueue('foto1');
    await enqueue('foto2');
    gateway.beginGate = Completer<void>();

    final leaving = runtime.appPaused();
    await tick();
    gateway.emit(BackgroundGraceSignal.expired);
    gateway.beginGate!.complete();
    await leaving;

    expect(transport.sent, isEmpty);
    expect(await stateOf('foto1'), JobState.pending);
    expect(await store.list(state: JobState.inFlight), isEmpty);
    expect(gateway.endedWith.last, 2, reason: 'el aviso dice las que quedan');
  });

  test('sin red al salir: pide la prórroga, no pierde nada y el aviso dice '
      'las fotos que quedan', () async {
    await enqueue('foto1');
    await enqueue('foto2');
    transport.respondWith(
      (_) =>
          const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
    );

    await runtime.appPaused();

    expect(await store.list(state: JobState.inFlight), isEmpty);
    expect(await store.list(state: JobState.done), isEmpty);
    expect(gateway.endedWith.last, 2);
    expect(transport.sent, hasLength(1), reason: 'sin red no se insiste');
  });

  test('un trabajo que espera su turno (reintento) no se manda al salir y la '
      'prórroga se suelta con la cuenta', () async {
    await enqueue('foto1');
    transport.script('foto1', [
      const JobRetry(error: JobError(code: 'http_503')),
    ]);
    runtime.appStarted();
    await tick();
    await runtime.engine.settled;
    expect(transport.sendsOf('foto1'), 1);

    await runtime.appPaused();

    expect(transport.sendsOf('foto1'), 1, reason: 'sigue esperando');
    expect(gateway.endedWith.last, 1);
    expect(await store.list(state: JobState.inFlight), isEmpty);
  });

  test('sin sesión no se pide la prórroga ni se manda nada', () async {
    await runtime.dispose();
    await grace.dispose();
    session.dispose();
    gateway = _Gateway();
    grace = BackgroundGrace(gateway: gateway, logger: const NullLogger());
    build(user: null);
    await enqueue('foto1');

    await runtime.appPaused();

    expect(gateway.calls.where((c) => c == 'begin'), isEmpty);
    expect(transport.sent, isEmpty);
  });

  test('salir, vencer, volver, salir y vencer otra vez: nada en vuelo, ningún '
      'intento gastado y cada salida pide su prórroga', () async {
    for (var round = 1; round <= 3; round++) {
      final id = 'foto$round';
      await enqueue(id);
      transport.hold(id);
      final leaving = runtime.appPaused();
      await tick();
      gateway.emit(BackgroundGraceSignal.ending);
      await leaving;
      transport.release(id);

      expect(await store.list(state: JobState.inFlight), isEmpty);
      expect((await store.get(id))!.attempts, 0);
      runtime.appResumed();
      await tick();
      await runtime.engine.settled;
      expect(
        await stateOf(id),
        JobState.done,
        reason: 'sale completa al volver',
      );
    }
    expect(gateway.calls.where((c) => c == 'begin'), hasLength(3));
  });

  test('si contar lo pendiente revienta, salir no lanza y suelta la '
      'prórroga', () async {
    await runtime.dispose();
    await grace.dispose();
    session.dispose();
    gateway = _Gateway();
    grace = BackgroundGrace(gateway: gateway, logger: const NullLogger());
    final broken = FlakyJobStore(store)..failList = true;
    runtime = SyncRuntime(
      store: broken,
      transport: transport,
      session: session = FakeSession(_user),
      connectivity: FakeConnectivity(),
      triggers: BroadcastSyncTriggers(),
      progress: progress,
      backgroundGrace: grace,
      clock: clock,
    );
    await enqueue('foto1');

    await expectLater(runtime.appPaused(), completes);

    expect(gateway.calls.where((c) => c == 'begin'), isEmpty);
  });
}
