// test/infra/sync/foreground/motor_y_servicio_test.dart
//
// M-37b (mobile#70) de punta a punta: el motor real sube trabajos y el servicio
// en primer plano se enciende con la primera transferencia, sigue mientras
// quedan subidas y desaparece al terminar la última.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/background_upload_preference.dart';
import 'package:gpg/infra/sync/foreground/sync_foreground_bridge.dart';
import 'package:gpg/infra/sync/foreground/upload_foreground_service.dart';
import 'package:gpg/infra/sync/foreground/upload_progress.dart';
import 'package:gpg/infra/sync/foreground/upload_service_gateway.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_progress.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

class _Gateway implements UploadServiceGateway {
  final List<String> calls = [];
  final List<String> bodies = [];

  @override
  Future<void> start(UploadNotificationContent content) async {
    calls.add('start');
    bodies.add(content.body);
  }

  @override
  Future<void> update(UploadNotificationContent content) async {
    calls.add('update');
    bodies.add(content.body);
  }

  @override
  Future<void> stop() async => calls.add('stop');
}

class _Preference implements BackgroundUploadPreference {
  bool enabled = true;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<void> setEnabled(bool value) async => enabled = value;

  @override
  Future<void> disableAfterFailure(BackgroundUploadFailure reason) async =>
      enabled = false;

  @override
  Future<BackgroundUploadFailure?> takePendingNotice() async => null;
}

void main() {
  late InMemoryJobStore store;
  late FakeClock clock;
  late FakeSession session;
  late FakeJobTransport transport;
  late BroadcastSyncProgress progress;
  late _Gateway gateway;
  late _Preference preference;
  late SyncEngine engine;
  late SyncForegroundBridge bridge;

  Future<void> enqueue(String id, JobType type, {int bytes = 100}) =>
      store.enqueue(
        NewJob(
          id: id,
          type: type,
          ownerId: 'u1',
          createdAt: clock.now(),
          payload: {'id': id, 'bytes': bytes},
        ),
      );

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    store = InMemoryJobStore();
    clock = FakeClock();
    session = FakeSession('u1');
    transport = FakeJobTransport();
    progress = BroadcastSyncProgress();
    gateway = _Gateway();
    preference = _Preference();
    engine = SyncEngine(
      store: store,
      transport: transport,
      session: session,
      clock: clock,
      progress: progress,
    );
    bridge = SyncForegroundBridge(
      progress: progress,
      service: UploadForegroundService(
        gateway: gateway,
        timerFactory: (d, cb) => Timer(const Duration(days: 1), cb),
      ),
      preference: preference,
    )..start();
  });

  tearDown(() async {
    await bridge.dispose();
    await engine.dispose();
    progress.dispose();
    session.dispose();
  });

  test('con tres fotos: se enciende, avanza y se apaga al terminar', () async {
    await enqueue('f1', JobType.photo);
    await enqueue('f2', JobType.photo);
    await enqueue('f3', JobType.photo);

    await engine.syncNow();
    await settle();

    expect(gateway.calls.first, 'start');
    expect(gateway.calls.last, 'stop');
    expect(gateway.calls.where((c) => c == 'start'), hasLength(1));
    expect(gateway.calls.where((c) => c == 'stop'), hasLength(1));
    expect(
      gateway.bodies,
      containsAll(['Foto 1 de 3', 'Foto 2 de 3', 'Foto 3 de 3']),
    );
    expect(bridge.isServiceRunning.value, isFalse);
    expect(transport.sent.map((j) => j.id), ['f1', 'f2', 'f3']);
  });

  test('un ciclo sin trabajos no toca el servicio', () async {
    await engine.syncNow();
    await settle();

    expect(gateway.calls, isEmpty);
  });

  test('si todo falla por la red, el servicio no queda encendido', () async {
    await enqueue('f1', JobType.photo);
    transport.respondWith(
      (job) =>
          const JobRetry(error: JobError(code: 'network'), networkDown: true),
    );

    await engine.syncNow();
    await settle();

    expect(bridge.isServiceRunning.value, isFalse);
    if (gateway.calls.isNotEmpty) expect(gateway.calls.last, 'stop');
  });

  test(
    'sin segundo plano la subida corre igual y no se enciende nada',
    () async {
      preference.enabled = false;
      await enqueue('f1', JobType.photo);

      await engine.syncNow();
      await settle();

      expect(gateway.calls, isEmpty);
      expect(transport.sent.map((j) => j.id), ['f1']);
    },
  );
}
