// test/data/repositories/job_queue_repository_test.dart
//
// SYNC-26 (mobile#42): la cola de reportes sobre el motor nuevo. Mantiene la
// interfaz `QueueRepository` (Ajustes, banner, exportador y borrado de reportes
// siguen igual) pero ya no toca la cola vieja.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/repositories/job_queue_repository.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/jobs/discard_recording_job_store.dart';
import 'package:gpg/infra/sync/jobs/report_job_enqueuer.dart';
import 'package:gpg/infra/sync/jobs/report_markers.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import '../../infra/sync/jobs/report_test_support.dart';

const _user = 'piletero-1';

void main() {
  late Directory dir;
  late Box<ReportDraftModel> draftsBox;
  late Box<dynamic> mappings;
  late ReportMarkers markers;
  late InMemoryJobStore inner;
  late JobStore store;
  late String? currentUser;
  late JobQueueRepository repo;
  final at = DateTime.utc(2026, 12, 21, 16);

  setUpAll(registerDraftAdapters);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('job_queue_repo_test_');
    Hive.init(dir.path);
    draftsBox = await Hive.openBox<ReportDraftModel>('drafts');
    mappings = await Hive.openBox<dynamic>('mappings');
    markers = ReportMarkers(mappings);
    inner = InMemoryJobStore();
    store = DiscardRecordingJobStore(
      inner: inner,
      onReportDiscarded: markers.markDiscarded,
    );
    currentUser = _user;
    repo = JobQueueRepository(
      draftsBox: draftsBox,
      enqueuer: ReportJobEnqueuer(
        jobStore: () => store,
        paths: PhotoPaths(documentsDirectory: () async => testDocuments),
        fileLength: (_) async => 10,
        now: () => at,
      ),
      markers: markers,
      jobStore: () => store,
      currentUserId: () => currentUser,
    );
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<ReportDraftModel> savedDraft({
    String id = '7_1',
    List<String> photos = const [],
  }) async {
    final draft = testDraft(id: id, photos: photos);
    await draftsBox.put(id, draft);
    return draft;
  }

  Future<void> setState(
    String id,
    JobState state, {
    JobError? error,
  }) async {
    final claimed = await inner.claimReady(ownerId: _user, now: at, limit: 50);
    for (final job in claimed) {
      if (job.id != id) {
        await inner.markPending(job.id, countAttempt: false);
        continue;
      }
      switch (state) {
        case JobState.done:
          await inner.markDone(id, at: at, result: {'reporte_id': 1});
        case JobState.invalid:
          await inner.markInvalid(id, error: error ?? const JobError(code: 'x'));
        case JobState.pending:
          await inner.markPending(id, error: error);
        case JobState.inFlight:
          break; // se queda en vuelo
      }
    }
  }

  group('enqueue', () {
    test('encola el reporte y sus fotos a nombre del usuario y deja la marca '
        'DESPUÉS de guardar los trabajos', () async {
      await savedDraft(photos: [photoPath('a.jpg')]);

      final result = await repo.enqueue('7_1');

      expect(result.isSuccess, isTrue);
      expect(result.value.id, '7_1');
      expect(result.value.status, QueueItemStatus.pending);
      final jobs = await inner.list();
      expect(jobs, hasLength(2));
      expect(jobs.map((j) => j.ownerId), everyElement(_user));
      expect(markers.enqueuedBy('7_1'), _user);
    });

    test('no marca el borrador: eso lo hace quien llama, después (D-12)', () async {
      final draft = await savedDraft();

      await repo.enqueue('7_1');

      expect(draftsBox.get('7_1')!.status, draft.status);
      expect(draftsBox.get('7_1')!.status, isNot(DraftStatus.complete));
    });

    test('repetir el pedido devuelve lo mismo, sin duplicar', () async {
      await savedDraft(photos: [photoPath('a.jpg')]);

      await repo.enqueue('7_1');
      final again = await repo.enqueue('7_1');

      expect(again.isSuccess, isTrue);
      expect(await inner.list(), hasLength(2));
    });

    test('sin sesión no encola y dice qué hacer', () async {
      await savedDraft();
      currentUser = null;

      final result = await repo.enqueue('7_1');

      expect(result.isFailure, isTrue);
      expect(result.error.message, reportWithoutSessionMessage);
      expect(await inner.list(), isEmpty);
    });

    test('un borrador que no existe es «no encontrado»', () async {
      final result = await repo.enqueue('nada');

      expect(result.isFailure, isTrue);
      expect(result.error.message, contains('Draft no encontrado'));
    });

    test('si el almacén falla, el borrador sigue como estaba y no queda '
        'marca', () async {
      await savedDraft();
      repo = JobQueueRepository(
        draftsBox: draftsBox,
        enqueuer: ReportJobEnqueuer(
          jobStore: () => null,
          paths: PhotoPaths(documentsDirectory: () async => testDocuments),
        ),
        markers: markers,
        jobStore: () => store,
        currentUserId: () => _user,
      );

      final result = await repo.enqueue('7_1');

      expect(result.isFailure, isTrue);
      expect(result.error.message, reportNotQueuedMessage);
      expect(markers.enqueuedBy('7_1'), isNull);
    });
  });

  group('el estado de un reporte combina el de todos sus trabajos', () {
    Future<void> queue() async {
      await savedDraft(photos: [photoPath('a.jpg')]);
      await repo.enqueue('7_1');
    }

    Future<Map<QueueItemStatus, int>> stats() async =>
        (await repo.getQueueStats()).value;

    test('pendiente', () async {
      await queue();
      expect((await stats())[QueueItemStatus.pending], 1);
      final item = (await repo.getQueueItemByReporte('7_1')).value!;
      expect(item.status, QueueItemStatus.pending);
      expect(item.reporteId, '7_1');
    });

    test('con el reporte hecho y la foto pendiente sigue pendiente', () async {
      await queue();
      await setState('7_1', JobState.done);

      final item = (await repo.getQueueItemByReporte('7_1')).value!;
      expect(item.status, QueueItemStatus.pending);
    });

    test('enviándose', () async {
      await queue();
      await inner.claimReady(ownerId: _user, now: at);

      expect((await stats())[QueueItemStatus.uploading], 1);
    });

    test('completado solo cuando el reporte y todas sus fotos están hechos',
        () async {
      await queue();
      await setState('7_1', JobState.done);
      final photoId = photoJobId('7_1', 'report_photos/a.jpg');
      await setState(photoId, JobState.done);

      expect((await stats())[QueueItemStatus.completed], 1);
    });

    test('fallido si el servidor rechazó el reporte o una foto, con su motivo',
        () async {
      await queue();
      await setState('7_1', JobState.done);
      final photoId = photoJobId('7_1', 'report_photos/a.jpg');
      await setState(
        photoId,
        JobState.invalid,
        error: const JobError(code: 'tipo_no_permitido', message: 'Ese tipo de archivo no se acepta.'),
      );

      final item = (await repo.getQueueItemByReporte('7_1')).value!;
      expect(item.status, QueueItemStatus.failed);
      expect(item.errorMessage, 'Ese tipo de archivo no se acepta.');
      expect((await stats())[QueueItemStatus.failed], 1);
    });

    test('solo cuenta lo del usuario de la sesión', () async {
      await queue();
      currentUser = 'otro';

      expect((await stats()).values, everyElement(0));
      expect((await repo.getQueueItems()).value, isEmpty);
    });

    test('getPendingItems solo trae los pendientes', () async {
      await queue();
      await savedDraft(id: '8_2');
      await repo.enqueue('8_2');
      await setState('8_2', JobState.invalid);

      final pending = (await repo.getPendingItems()).value;
      expect(pending.map((i) => i.id), ['7_1']);
    });

    test('sin motor (sin almacén) la cola está vacía, no falla', () async {
      repo = JobQueueRepository(
        draftsBox: draftsBox,
        enqueuer: ReportJobEnqueuer(
          jobStore: () => null,
          paths: PhotoPaths(documentsDirectory: () async => testDocuments),
        ),
        markers: markers,
        jobStore: () => null,
        currentUserId: () => _user,
      );

      expect((await repo.getQueueItems()).value, isEmpty);
      expect((await repo.getQueueItemByReporte('7_1')).value, isNull);
    });
  });

  group('retry y cancel', () {
    test('«Reintentar» vuelve a la cola lo que el servidor rechazó', () async {
      await savedDraft(photos: [photoPath('a.jpg')]);
      await repo.enqueue('7_1');
      await setState('7_1', JobState.invalid);

      final result = await repo.retry('7_1');

      expect(result.isSuccess, isTrue);
      expect((await inner.get('7_1'))!.state, JobState.pending);
    });

    test('«Reintentar» un reporte que no existe es «no encontrado»', () async {
      final result = await repo.retry('nada');

      expect(result.isFailure, isTrue);
    });

    test('cancelar descarta el reporte con sus fotos y deja constancia', () async {
      await savedDraft(photos: [photoPath('a.jpg')]);
      await repo.enqueue('7_1');

      final result = await repo.cancel('7_1');

      expect(result.isSuccess, isTrue);
      expect(await inner.list(), isEmpty);
      expect(markers.isDiscarded('7_1'), isTrue);
    });

    test('no se puede cancelar un reporte que se está enviando ahora', () async {
      await savedDraft();
      await repo.enqueue('7_1');
      await inner.claimReady(ownerId: _user, now: at);

      final result = await repo.cancel('7_1');

      expect(result.isFailure, isTrue);
      expect(result.error.message, reportBeingSentMessage);
      expect(await inner.list(), hasLength(1));
    });

    test('limpiar completados no borra nada (se purgan solos a los 7 días)',
        () async {
      final result = await repo.clearCompleted();

      expect(result.value, 0);
    });

    test('refreshFromDisk no hace nada: ya no hay otro proceso que escriba',
        () async {
      expect((await repo.refreshFromDisk()).isSuccess, isTrue);
    });
  });
}
