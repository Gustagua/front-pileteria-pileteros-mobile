// test/infra/sync/runtime/sync_exit_grace_test.dart
//
// M-38b (SYNC-31): al salir de la app en iOS, el motor pide la prórroga, manda
// primero los datos y sigue la foto mientras alcance; si la prórroga vence, el
// trabajo queda `pendiente` (nunca `en vuelo`) y al volver sale completo.
// Se arma el motor real con los dobles del paquete y una prórroga de mentira.
//
// Casos límite: salir dos veces seguidas, volver antes de que venza, el aviso
// de vencimiento sin el de «ya casi», la prórroga que el sistema no da, nada
// pendiente, y un aviso que llega después de volver.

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

const _user = 'u1';

class _FakeGateway implements BackgroundGraceGateway {
  final List<String> calls = [];
  final List<int> endedWith = [];
  final List<int> updatedWith = [];
  final StreamController<BackgroundGraceSignal> _signals =
      StreamController<BackgroundGraceSignal>.broadcast(sync: true);
  bool grant = true;
  int begins = 0;
  int? lastBeginPhotos;

  @override
  Future<bool> begin(PendingPhotosNotice notice) async {
    calls.add('begin');
    begins++;
    lastBeginPhotos = notice.remainingPhotos;
    return grant;
  }

  @override
  Future<void> updateNotice(PendingPhotosNotice notice) async {
    calls.add('update');
    updatedWith.add(notice.remainingPhotos);
  }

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
  late FakeConnectivity connectivity;
  late FakeJobTransport transport;
  late BroadcastSyncProgress progress;
  late _FakeGateway gateway;
  late BackgroundGrace grace;
  late SyncRuntime runtime;

  Future<void> enqueue(String id, {JobType type = JobType.report}) =>
      store.enqueue(
        NewJob(
          id: id,
          type: type,
          ownerId: _user,
          createdAt: clock.now(),
          payload: {'id': id},
        ),
      );

  Future<void> photos(int count) async {
    for (var i = 1; i <= count; i++) {
      await enqueue('foto$i', type: JobType.photo);
    }
  }

  Future<JobState> stateOf(String id) async => (await store.get(id))!.state;

  List<String> sentIds() => [for (final job in transport.sent) job.id];

  Future<void> tick() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Arranca un ciclo que se queda con la foto 1 en el aire.
  Future<void> startWithPhotoInTheAir() async {
    transport.hold('foto1');
    runtime.appStarted();
    await tick();
    expect(await stateOf('foto1'), JobState.inFlight);
  }

  setUp(() {
    store = InMemoryJobStore();
    clock = FakeClock();
    connectivity = FakeConnectivity();
    transport = FakeJobTransport();
    progress = BroadcastSyncProgress();
    gateway = _FakeGateway();
    grace = BackgroundGrace(gateway: gateway, logger: const NullLogger());
    session = FakeSession(_user);
    runtime = SyncRuntime(
      store: store,
      transport: transport,
      session: session,
      connectivity: connectivity,
      triggers: BroadcastSyncTriggers(),
      progress: progress,
      backgroundGrace: grace,
      clock: clock,
    );
  });

  tearDown(() async {
    await runtime.dispose();
    await grace.dispose();
    progress.dispose();
    session.dispose();
    connectivity.dispose();
  });

  group('al salir', () {
    test('con fotos pendientes pide la prórroga con la cuenta de fotos y la '
        'suelta cuando no queda nada', () async {
      await photos(3);

      await runtime.appPaused();

      expect(gateway.begins, 1);
      expect(gateway.lastBeginPhotos, 3);
      expect(gateway.calls.last, 'end');
      expect(gateway.endedWith.last, 0, reason: 'todo salió: sin aviso');
      expect(sentIds(), ['foto1', 'foto2', 'foto3']);
    });

    test('sin nada pendiente no pide prórroga', () async {
      await runtime.appPaused();

      expect(gateway.begins, 0);
    });

    test('un dato que espera sale antes que las fotos', () async {
      await photos(2);
      await enqueue('reporte');
      await enqueue('visita', type: JobType.visitEntry);

      await runtime.appPaused();

      expect(sentIds(), ['reporte', 'visita', 'foto1', 'foto2']);
    });

    test('un dato que entra mientras sube la foto sale antes que la '
        'siguiente', () async {
      await photos(2);
      await startWithPhotoInTheAir();
      await enqueue('reporte');

      final leaving = runtime.appPaused();
      await tick();
      transport.release('foto1');
      await leaving;

      expect(sentIds(), ['foto1', 'reporte', 'foto2']);
    });

    test('si el sistema no da la prórroga, la subida sigue igual y no '
        'corta nada', () async {
      gateway.grant = false;
      await photos(2);

      await runtime.appPaused();

      expect(sentIds(), ['foto1', 'foto2']);
      expect(await store.list(state: JobState.pending), isEmpty);
    });

    test('dos salidas seguidas piden una sola prórroga', () async {
      await photos(2);
      await startWithPhotoInTheAir();

      final first = runtime.appPaused();
      final second = runtime.appPaused();
      await tick();
      transport.release('foto1');
      await Future.wait([first, second]);

      expect(gateway.begins, 1);
      expect(gateway.calls.where((c) => c == 'end'), hasLength(1));
    });

    test('al terminar cada trabajo el aviso nativo recibe la cuenta nueva',
        () async {
      await photos(3);
      await startWithPhotoInTheAir();

      final leaving = runtime.appPaused();
      await tick();
      transport.release('foto1');
      await leaving;

      expect(gateway.updatedWith, isNotEmpty);
      expect(gateway.updatedWith.last, lessThan(3));
    });
  });

  group('si vence la prórroga', () {
    test('«ya casi»: la foto en el aire queda pendiente, no en vuelo, y '
        'el aviso dice las fotos que quedan', () async {
      await photos(3);
      await startWithPhotoInTheAir();

      final leaving = runtime.appPaused();
      await tick();
      gateway.emit(BackgroundGraceSignal.ending);
      await leaving;

      expect(await stateOf('foto1'), JobState.pending);
      expect(await store.list(state: JobState.inFlight), isEmpty);
      expect(sentIds(), ['foto1'], reason: 'no sale ninguna más');
      expect(gateway.endedWith.last, 3);
    });

    test('el corte no gasta un intento de la foto', () async {
      await photos(1);
      await startWithPhotoInTheAir();

      final leaving = runtime.appPaused();
      await tick();
      gateway.emit(BackgroundGraceSignal.ending);
      await leaving;

      expect((await store.get('foto1'))!.attempts, 0);
    });

    test('«venció» sin el «ya casi» también corta limpio', () async {
      await photos(2);
      await startWithPhotoInTheAir();

      final leaving = runtime.appPaused();
      await tick();
      gateway.emit(BackgroundGraceSignal.expired);
      await leaving;

      expect(await stateOf('foto1'), JobState.pending);
      expect(await store.list(state: JobState.inFlight), isEmpty);
    });

    test('los datos ya habían salido antes del corte', () async {
      await photos(2);
      await enqueue('reporte');
      transport.hold('foto1');

      final leaving = runtime.appPaused();
      await tick();
      gateway.emit(BackgroundGraceSignal.ending);
      await leaving;

      expect(await stateOf('reporte'), JobState.done);
      expect(await stateOf('foto1'), JobState.pending);
      expect(await stateOf('foto2'), JobState.pending);
    });

    test('al volver, lo cortado sale completo y la prórroga no queda '
        'colgada', () async {
      await photos(2);
      await startWithPhotoInTheAir();
      final leaving = runtime.appPaused();
      await tick();
      gateway.emit(BackgroundGraceSignal.expired);
      await leaving;
      transport.release('foto1');

      runtime.appResumed();
      await tick();
      await runtime.engine.settled;

      expect(await store.list(state: JobState.done), hasLength(2));
      expect(await store.list(state: JobState.pending), isEmpty);
    });
  });

  group('al volver', () {
    test('antes de que venza: el motor sigue y la prórroga se suelta sin '
        'aviso', () async {
      await photos(2);
      await startWithPhotoInTheAir();
      final leaving = runtime.appPaused();
      await tick();

      runtime.appResumed();
      transport.release('foto1');
      await leaving;
      await tick();
      await runtime.engine.settled;

      expect(await store.list(state: JobState.done), hasLength(2));
      expect(gateway.endedWith.every((n) => n == 0), isTrue);
    });

    test('un «ya casi» que llega después de volver no corta el motor',
        () async {
      await photos(2);
      await startWithPhotoInTheAir();
      final leaving = runtime.appPaused();
      await tick();
      runtime.appResumed();

      gateway.emit(BackgroundGraceSignal.ending);
      transport.release('foto1');
      await leaving;
      await tick();
      await runtime.engine.settled;

      expect(await store.list(state: JobState.done), hasLength(2));
    });

    test('salir, volver y salir otra vez: pide una prórroga por salida',
        () async {
      await photos(2);
      await startWithPhotoInTheAir();
      final first = runtime.appPaused();
      await tick();
      runtime.appResumed();
      final second = runtime.appPaused();
      await tick();
      transport.release('foto1');
      await Future.wait([first, second]);
      await runtime.engine.settled;

      expect(gateway.begins, 2);
      expect(await store.list(state: JobState.done), hasLength(2));
    });
  });
}
