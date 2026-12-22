import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const kUser = 'u1';

/// El motor armado con los dobles de los puertos, para los tests del motor.
final class EngineRig {
  EngineRig({
    InMemoryJobStore? store,
    FakeClock? clock,
    String? user = kUser,
    this.onError,
    Duration enqueueDebounce = const Duration(seconds: 2),
    List<SyncCycleTask> cycleTasks = const [],
    PhotoUploadPolicy photoPolicy = const AlwaysUploadPhotos(),
  }) : store = store ?? InMemoryJobStore(),
       clock = clock ?? FakeClock(),
       session = FakeSession(user) {
    engine = SyncEngine(
      store: this.store,
      transport: transport,
      session: session,
      clock: this.clock,
      progress: progress,
      triggers: triggers,
      photoPolicy: photoPolicy,
      cycleTasks: cycleTasks,
      enqueueDebounce: enqueueDebounce,
      onError: onError,
    );
  }

  final InMemoryJobStore store;
  final FakeClock clock;
  final FakeSession session;
  final transport = FakeJobTransport();
  final progress = InMemorySyncProgress();
  final triggers = InMemorySyncTriggers();
  final void Function(Object, StackTrace)? onError;
  late final SyncEngine engine;

  Future<SyncJob> enqueue(
    String id, {
    JobType type = JobType.report,
    String owner = kUser,
    List<String> dependsOn = const [],
    int? bytes,
  }) => store.enqueue(
    NewJob(
      id: id,
      type: type,
      ownerId: owner,
      createdAt: clock.now(),
      dependsOn: dependsOn,
      payload: {'id': id, if (bytes != null) SyncJob.payloadBytesKey: bytes},
    ),
  );

  Future<List<SyncJob>> withState(JobState state) => store.list(state: state);

  Future<JobState> stateOf(String id) async => (await store.get(id))!.state;

  /// Dispara [reason] y deja que el motor lo reciba (el puerto entrega los
  /// disparos en el turno siguiente del bucle de eventos).
  Future<void> fire(SyncTriggerReason reason) async {
    triggers.fire(reason);
    await Future<void>.delayed(Duration.zero);
  }

  /// Deja correr lo que arrancó solo (disparos, temporizadores) hasta que el
  /// motor quede quieto.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
      await engine.settled;
    }
  }

  /// Mueve el reloj y deja correr lo que despertó.
  Future<void> advance(Duration by) async {
    clock.advance(by);
    await settle();
  }

  Future<void> dispose() async {
    await engine.dispose();
    triggers.dispose();
    progress.dispose();
    session.dispose();
  }
}
