// test/infra/sync/runtime/sync_runtime_measurement_test.dart
//
// SYNC-34 (mobile#41): el cableado de la medición con el ciclo de vida. Al
// abrir y al volver se mira la antigüedad de la cola; al salir se saca lo
// juntado; y el motor con medición confirma las fotos igual que sin ella.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/crash_reporting/crash_reporter.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/measurement/measuring_job_store.dart';
import 'package:gpg/infra/sync/measurement/sync_measurement_recorder.dart';
import 'package:gpg/infra/sync/measurement/sync_measurement_task.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_triggers.dart';
import 'package:gpg/infra/sync/runtime/sync_runtime.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _user = 'u1';

final class _Reporter implements CrashReporter {
  final List<String> names = [];
  final List<Map<String, dynamic>> contexts = [];

  @override
  bool get isEnabled => true;

  @override
  void captureMeasurement(String name, {Map<String, dynamic>? ctx}) {
    names.add(name);
    contexts.add(ctx ?? const {});
  }

  @override
  void captureError(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {}

  @override
  void identifyUser(String userId) {}

  @override
  void clearUser() {}
}

final class _OkTransport implements JobTransport {
  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async =>
      const JobDone();
}

void main() {
  late InMemoryJobStore inner;
  late FakeClock clock;
  late FakeSession session;
  late FakeConnectivity connectivity;
  late _Reporter reporter;
  late SyncRuntime runtime;

  setUp(() {
    inner = InMemoryJobStore();
    clock = FakeClock(DateTime.utc(2026, 12, 21, 12));
    connectivity = FakeConnectivity();
    session = FakeSession(_user);
    reporter = _Reporter();
    final recorder = SyncMeasurementRecorder(
      reporter: reporter,
      store: inner,
      currentUserId: () => session.currentUserId,
      clock: clock,
    );
    runtime = SyncRuntime(
      store: MeasuringJobStore(inner: inner, recorder: recorder),
      transport: _OkTransport(),
      session: session,
      connectivity: connectivity,
      triggers: BroadcastSyncTriggers(),
      clock: clock,
      measurement: recorder,
      cycleTasks: [SyncMeasurementTask(recorder)],
    );
  });

  tearDown(() async {
    await runtime.dispose();
    session.dispose();
    connectivity.dispose();
  });

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
      await runtime.engine.settled;
    }
  }

  NewJob photo(String id) => NewJob(
    id: id,
    type: JobType.photo,
    ownerId: _user,
    createdAt: clock.now(),
    payload: PhotoJobPayload.forCapturedFile(
      photoId: id,
      reportLocalId: 'r',
      relativePath: 'report_photos/r_1.jpg',
      bytes: 2000000,
    ).toJson(),
  );

  test(
    'abrir la app con algo pendiente informa la antigüedad de la cola',
    () async {
      // Sin red: el ciclo no sube nada y el estado de la cola sale igual.
      connectivity.setKind(NetworkKind.none);
      await inner.enqueue(photo('f1'));
      clock.advance(const Duration(hours: 5));

      runtime.appStarted();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(reporter.names, contains(syncMeasureQueueEvent));
      final queue =
          reporter.contexts[reporter.names.indexOf(syncMeasureQueueEvent)];
      expect(queue['mas_antiguo_s'], 5 * 3600);
    },
  );

  test(
    'volver a primer plano también la mira, pero no más de una vez por hora',
    () async {
      await inner.enqueue(photo('f1'));
      clock.advance(const Duration(minutes: 1));

      runtime.appResumed();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      runtime.appResumed();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(
        reporter.names.where((n) => n == syncMeasureQueueEvent),
        hasLength(1),
      );
    },
  );

  test(
    'una foto subida por el motor con medición queda hecha y medida',
    () async {
      await runtime.jobStore.enqueue(photo('f1'));
      await runtime.engine.syncNow();
      await settle();
      await runtime.appPaused();

      expect((await inner.get('f1'))!.state, JobState.done);
      expect(reporter.names, contains(syncMeasurePhotosEvent));
      final photos =
          reporter.contexts[reporter.names.indexOf(syncMeasurePhotosEvent)];
      expect(photos['cantidad'], 1);
      expect(photos['bytes_maximo'], 2000000);
    },
  );

  test(
    'salir de la app saca lo juntado aunque el ciclo no haya cerrado',
    () async {
      // Se confirma por afuera del ciclo (no corre la tarea): al salir, sale.
      final store = runtime.jobStore;
      await store.enqueue(photo('f1'));
      await store.claimReady(ownerId: _user, now: clock.now());
      await store.markDone('f1', at: clock.now());
      expect(reporter.names, isEmpty);

      await runtime.appPaused();

      expect(reporter.names, contains(syncMeasurePhotosEvent));
    },
  );
}
