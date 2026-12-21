// test/infra/sync/runtime/enqueue_notifying_job_store_test.dart
//
// SYNC-22 (mobile#65): encolar es un disparador. El envoltorio pasa el mismo
// contrato que el almacén de adentro y avisa solo cuando un trabajo se guardó.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_triggers.dart';
import 'package:gpg/infra/sync/runtime/enqueue_notifying_job_store.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

NewJob _job(String id, {List<String> dependsOn = const []}) => NewJob(
  id: id,
  type: JobType.report,
  ownerId: 'u1',
  createdAt: DateTime.utc(2026, 12, 21, 12),
  dependsOn: dependsOn,
  payload: {'id': id},
);

void main() {
  runJobStoreContract(
    'con aviso al encolar (sobre memoria)',
    () async => EnqueueNotifyingJobStore(
      inner: InMemoryJobStore(),
      triggers: BroadcastSyncTriggers(),
    ),
  );

  group('avisos', () {
    late BroadcastSyncTriggers triggers;
    late List<SyncTriggerReason> fired;
    late EnqueueNotifyingJobStore store;

    setUp(() {
      triggers = BroadcastSyncTriggers();
      fired = [];
      triggers.triggers.listen(fired.add);
      store = EnqueueNotifyingJobStore(
        inner: InMemoryJobStore(),
        triggers: triggers,
      );
    });

    tearDown(() => triggers.dispose());

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('enqueue avisa una vez, después de guardar', () async {
      await store.enqueue(_job('r1'));
      await settle();

      expect(fired, [SyncTriggerReason.jobEnqueued]);
      expect(await store.get('r1'), isNotNull);
    });

    test('enqueueAll avisa una sola vez por el lote', () async {
      await store.enqueueAll([_job('r1'), _job('r2')]);
      await settle();

      expect(fired, [SyncTriggerReason.jobEnqueued]);
    });

    test('un lote vacío no avisa', () async {
      await store.enqueueAll(const []);
      await settle();

      expect(fired, isEmpty);
    });

    test('un encolado que falla no avisa y propaga el error', () async {
      await expectLater(
        store.enqueue(_job('r2', dependsOn: const ['no-existe'])),
        throwsA(isA<SyncStoreError>()),
      );
      await settle();

      expect(fired, isEmpty);
    });

    test('reencolar un fallido no avisa: lo pide la pantalla', () async {
      await store.enqueue(_job('r1'));
      await store.claimReady(
        ownerId: 'u1',
        now: DateTime.utc(2026, 12, 21, 12),
      );
      await store.markInvalid(
        'r1',
        error: const JobError(code: 'x', message: 'x'),
      );
      fired.clear();

      await store.requeue('r1');
      await settle();

      expect(fired, isEmpty);
    });
  });
}
