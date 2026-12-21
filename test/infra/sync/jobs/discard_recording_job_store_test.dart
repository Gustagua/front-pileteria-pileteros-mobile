// test/infra/sync/jobs/discard_recording_job_store_test.dart
//
// SYNC-26 (mobile#42): descartar el trabajo de un reporte deja constancia, venga
// de donde venga el descarte; descartar otra cosa no.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/jobs/discard_recording_job_store.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

void main() {
  late InMemoryJobStore inner;
  late DiscardRecordingJobStore store;
  late List<String> discarded;
  final at = DateTime.utc(2026, 12, 21, 16);

  NewJob job(String id, JobType type, {List<String> dependsOn = const []}) =>
      NewJob(
        id: id,
        type: type,
        ownerId: 'u',
        createdAt: at,
        dependsOn: dependsOn,
        group: 'r1',
      );

  setUp(() {
    inner = InMemoryJobStore();
    discarded = [];
    store = DiscardRecordingJobStore(
      inner: inner,
      onReportDiscarded: (id) async => discarded.add(id),
    );
  });

  Future<void> invalidate(String id) async {
    final claimed = await inner.claimReady(ownerId: 'u', now: at, limit: 10);
    for (final j in claimed) {
      if (j.id == id) {
        await inner.markInvalid(id, error: const JobError(code: 'x'));
      } else {
        await inner.markPending(j.id, countAttempt: false);
      }
    }
  }

  test('descartar un reporte avisa su id y arrastra a sus fotos', () async {
    await store.enqueueAll([
      job('r1', JobType.report),
      job('p1', JobType.photo, dependsOn: ['r1']),
    ]);
    await invalidate('r1');

    final deleted = await store.discard('r1');

    expect(deleted, ['r1', 'p1']);
    expect(discarded, ['r1']);
  });

  test('descartar una foto sola no deja constancia de ningún reporte', () async {
    await store.enqueueAll([
      job('r1', JobType.report),
      job('p1', JobType.photo, dependsOn: ['r1']),
    ]);
    await store.markDone(
      (await inner.claimReady(ownerId: 'u', now: at)).single.id,
      at: at,
    );
    await invalidate('p1');

    await store.discard('p1');

    expect(discarded, isEmpty);
  });

  test('descartar un producto o algo que no existe tampoco', () async {
    await store.enqueue(job('prod', JobType.product));
    await invalidate('prod');

    await store.discard('prod');
    await store.discard('no-existe');

    expect(discarded, isEmpty);
  });

  test('si el trabajo se está enviando el descarte falla y no deja constancia',
      () async {
    await store.enqueue(job('r1', JobType.report));
    await inner.claimReady(ownerId: 'u', now: at);

    await expectLater(store.discard('r1'), throwsA(isA<SyncStoreError>()));
    expect(discarded, isEmpty);
    expect(await inner.get('r1'), isNotNull);
  });

  test('si no se puede escribir la constancia, el descarte igual se hace', () async {
    store = DiscardRecordingJobStore(
      inner: inner,
      onReportDiscarded: (_) async => throw StateError('disco lleno'),
    );
    await store.enqueue(job('r1', JobType.report));
    await invalidate('r1');

    final deleted = await store.discard('r1');

    expect(deleted, ['r1']);
  });

  test('delega encolar, leer y cambiar de estado en el almacén de adentro',
      () async {
    await store.enqueue(job('r1', JobType.report));

    expect((await store.get('r1'))!.state, JobState.pending);
    expect(await store.list(state: JobState.pending), hasLength(1));
    final claimed = await store.claimReady(ownerId: 'u', now: at);
    await store.markDone(claimed.single.id, at: at);
    expect((await inner.get('r1'))!.state, JobState.done);
    expect(await store.purgeDone(before: at.add(const Duration(days: 1))), 1);
  });
}
