// test/infra/sync/jobs/report_reconciler_test.dart
//
// SYNC-26 (mobile#42; D-12, T-09; decisión del orquestador del 21/12/2026, P2):
// primero se guarda el trabajo y después se marca el borrador; al arrancar, una
// reconciliación compara los dos lados por los ids y repara lo que falte, sin
// duplicar nada y sin resucitar lo que el piletero descartó.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/jobs/discard_recording_job_store.dart';
import 'package:gpg/infra/sync/jobs/report_job_enqueuer.dart';
import 'package:gpg/infra/sync/jobs/report_markers.dart';
import 'package:gpg/infra/sync/jobs/report_reconciler.dart';
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import 'report_test_support.dart';

const _user = 'piletero-1';

void main() {
  late Directory dir;
  late Box<dynamic> mappings;
  late ReportMarkers markers;
  late InMemoryJobStore store;
  late List<ReportDraftModel> drafts;
  late List<String> markedComplete;
  late ReportReconciler reconciler;
  final at = DateTime.utc(2026, 12, 21, 15);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('report_reconciler_test_');
    Hive.init(dir.path);
    mappings = await Hive.openBox<dynamic>('mappings');
    markers = ReportMarkers(mappings);
    store = InMemoryJobStore();
    drafts = [];
    markedComplete = [];
    reconciler = ReportReconciler(
      drafts: () => drafts,
      markDraftComplete: (id) async => markedComplete.add(id),
      store: store,
      enqueuer: ReportJobEnqueuer(
        jobStore: () => store,
        paths: PhotoPaths(documentsDirectory: () async => testDocuments),
        fileLength: (_) async => 100,
        now: () => at,
      ),
      markers: markers,
    );
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  ReportDraftModel draft({
    String id = '7_1',
    DraftStatus status = DraftStatus.complete,
    List<String> photos = const [],
  }) => testDraft(id: id, status: status, photos: photos);

  Future<void> enqueued(ReportDraftModel d, {String owner = _user}) async {
    await ReportJobEnqueuer(
      jobStore: () => store,
      paths: PhotoPaths(documentsDirectory: () async => testDocuments),
      fileLength: (_) async => 100,
      now: () => at,
    ).enqueue(d, ownerId: owner);
  }

  group('la app murió entre guardar el trabajo y marcar el borrador', () {
    test('el trabajo existe y el borrador no está marcado: se completa la marca '
        'y el reporte sale igual', () async {
      final d = draft(status: DraftStatus.inProgress, photos: [photoPath('a.jpg')]);
      drafts = [d];
      await enqueued(d);

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.markedComplete, 1);
      expect(markedComplete, [d.localId]);
      expect(await store.list(), hasLength(2)); // no se encoló nada de más
    });

    test('un borrador que nunca se envió (sin trabajo) no se toca', () async {
      drafts = [draft(status: DraftStatus.inProgress)];

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.markedComplete, 0);
      expect(markedComplete, isEmpty);
      expect(await store.list(), isEmpty);
    });

    test('un borrador ya marcado y con su trabajo no necesita nada', () async {
      final d = draft();
      drafts = [d];
      await enqueued(d);

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.markedComplete, 0);
      expect(result.requeued, 0);
    });

    test('el trabajo de otro usuario no completa el borrador de este', () async {
      final d = draft(status: DraftStatus.inProgress);
      drafts = [d];
      await enqueued(d, owner: 'otro');

      await reconciler.reconcile(ownerId: _user);

      expect(markedComplete, isEmpty);
    });
  });

  group('el almacén se apartó y falta lo que ya estaba encolado', () {
    test('se vuelve a encolar desde el borrador, con los mismos ids', () async {
      final d = draft(photos: [photoPath('a.jpg'), photoPath('b.jpg')]);
      drafts = [d];
      await enqueued(d);
      await markers.markEnqueued(d.localId, _user);
      final idsBefore = {for (final j in await store.list()) j.id};
      // El almacén se apartó: arranca vacío.
      store = InMemoryJobStore();
      reconciler = ReportReconciler(
        drafts: () => drafts,
        markDraftComplete: (id) async => markedComplete.add(id),
        store: store,
        enqueuer: ReportJobEnqueuer(
          jobStore: () => store,
          paths: PhotoPaths(documentsDirectory: () async => testDocuments),
          fileLength: (_) async => 100,
          now: () => at,
        ),
        markers: markers,
      );

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.requeued, 1);
      expect({for (final j in await store.list()) j.id}, idsBefore);
      final report = (await store.get(d.localId))!;
      expect(report.ownerId, _user);
      expect((await store.list(lane: JobLane.photos)), hasLength(2));
    });

    test('repetir la reconciliación no duplica nada', () async {
      final d = draft(photos: [photoPath('a.jpg')]);
      drafts = [d];
      await markers.markEnqueued(d.localId, _user);

      await reconciler.reconcile(ownerId: _user);
      final again = await reconciler.reconcile(ownerId: _user);

      expect(again.requeued, 0);
      expect(await store.list(), hasLength(2));
    });

    test('un reporte que el servidor ya confirmó no se vuelve a encolar', () async {
      final d = draft();
      drafts = [d];
      await markers.markEnqueued(d.localId, _user);
      await markers.markConfirmed(d.localId, '901');

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.requeued, 0);
      expect(await store.list(), isEmpty);
    });

    test('un reporte que el piletero descartó no se vuelve a encolar', () async {
      final d = draft();
      drafts = [d];
      await markers.markEnqueued(d.localId, _user);
      await markers.markDiscarded(d.localId);

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.requeued, 0);
      expect(await store.list(), isEmpty);
    });

    test('un borrador marcado que nadie encoló con el motor nuevo (de otro '
        'usuario o de la cola vieja) no se envía a nombre de este', () async {
      drafts = [draft(id: 'viejo_1'), draft(id: 'ajeno_2')];
      await markers.markEnqueued('ajeno_2', 'otro-usuario');

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.requeued, 0);
      expect(await store.list(), isEmpty);
    });

    test('si no se puede volver a encolar, lo cuenta y sigue con los demás', () async {
      final bad = draft(id: 'malo_1', photos: ['/tmp/fuera.jpg']);
      final good = draft(id: 'bueno_2');
      drafts = [bad, good];
      await markers.markEnqueued(bad.localId, _user);
      await markers.markEnqueued(good.localId, _user);

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.failed, 1);
      expect(result.requeued, 1);
      expect(await store.get('bueno_2'), isNotNull);
      expect(await store.get('malo_1'), isNull);
    });

    test('si no se pueden leer los borradores no lanza', () async {
      reconciler = ReportReconciler(
        drafts: () => throw StateError('box cerrado'),
        markDraftComplete: (_) async {},
        store: store,
        enqueuer: ReportJobEnqueuer(
          jobStore: () => store,
          paths: PhotoPaths(documentsDirectory: () async => testDocuments),
        ),
        markers: markers,
      );

      final result = await reconciler.reconcile(ownerId: _user);

      expect(result.failed, 1);
    });
  });

  group('descartar deja constancia, venga de donde venga', () {
    test('descartar el reporte por el almacén escribe la marca y la '
        'reconciliación no lo resucita', () async {
      final d = draft(photos: [photoPath('a.jpg')]);
      drafts = [d];
      await markers.markEnqueued(d.localId, _user);
      await enqueued(d);
      final recording = DiscardRecordingJobStore(
        inner: store,
        onReportDiscarded: markers.markDiscarded,
      );
      await _invalidate(store);

      final deleted = await recording.discard(d.localId);

      expect(deleted, hasLength(2)); // el reporte y su foto
      expect(markers.isDiscarded(d.localId), isTrue);
      final result = await reconciler.reconcile(ownerId: _user);
      expect(result.requeued, 0);
      expect(await store.list(), isEmpty);
    });
  });

  group('recordConfirmed', () {
    Future<void> done(String id, {Map<String, Object?>? result}) async {
      final claimed = await store.claimReady(
        ownerId: _user,
        now: at,
        limit: 10,
      );
      for (final job in claimed) {
        if (job.id == id) {
          await store.markDone(id, at: at, result: result);
        } else {
          await store.markPending(job.id, countAttempt: false);
        }
      }
    }

    test('deja constancia cuando el reporte y todas sus fotos están hechos',
        () async {
      final d = draft(photos: [photoPath('a.jpg')]);
      await enqueued(d);
      await done(d.localId, result: {'reporte_id': 901});
      final photoId = photoJobId(d.localId, 'report_photos/a.jpg');
      await done(photoId, result: {'estado': 'vinculada'});

      final written = await reconciler.recordConfirmed();

      expect(written, 1);
      expect(markers.isConfirmed(d.localId), isTrue);
      expect(mappings.get(ReportMarkers.confirmedKey(d.localId)), '901');
      expect(await reconciler.recordConfirmed(), 0); // no repite
    });

    test('con una foto sin enviar todavía no está confirmado', () async {
      final d = draft(photos: [photoPath('a.jpg')]);
      await enqueued(d);
      await done(d.localId, result: {'reporte_id': 901});

      expect(await reconciler.recordConfirmed(), 0);
      expect(markers.isConfirmed(d.localId), isFalse);
    });

    test('con una foto inválida tampoco', () async {
      final d = draft(photos: [photoPath('a.jpg')]);
      await enqueued(d);
      await done(d.localId, result: {'reporte_id': 901});
      final photoId = photoJobId(d.localId, 'report_photos/a.jpg');
      final claimed = await store.claimReady(ownerId: _user, now: at);
      expect(claimed.single.id, photoId);
      await store.markInvalid(photoId, error: const JobError(code: 'x'));

      expect(await reconciler.recordConfirmed(), 0);
    });
  });
}

/// Deja el reporte inválido en [store] (descartar solo vale sobre lo que no
/// está en vuelo): lo toma y lo marca inválido.
Future<void> _invalidate(JobStore store) async {
  final claimed = await store.claimReady(
    ownerId: _user,
    now: DateTime.utc(2026, 12, 21, 15),
  );
  await store.markInvalid(
    claimed.single.id,
    error: const JobError(code: 'pileta_no_asignada'),
  );
}
