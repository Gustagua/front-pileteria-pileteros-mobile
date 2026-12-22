// test/data/repositories/job_queue_repository_owner_test.dart
//
// mobile#102: nunca se envía un borrador a nombre de otro usuario.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/repositories/job_queue_repository.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/jobs/discard_recording_job_store.dart';
import 'package:gpg/infra/sync/jobs/report_job_enqueuer.dart';
import 'package:gpg/infra/sync/jobs/report_markers.dart';
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/testing.dart';

import '../../infra/sync/jobs/report_test_support.dart';

void main() {
  late Directory dir;
  late Box<ReportDraftModel> draftsBox;
  late Box<dynamic> mappings;
  late InMemoryJobStore inner;
  late String? currentUser;
  late JobQueueRepository repo;
  final at = DateTime.utc(2026, 12, 21, 16);

  setUpAll(registerDraftAdapters);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('job_queue_owner_test_');
    Hive.init(dir.path);
    draftsBox = await Hive.openBox<ReportDraftModel>('drafts');
    mappings = await Hive.openBox<dynamic>('mappings');
    final markers = ReportMarkers(mappings);
    inner = InMemoryJobStore();
    final store = DiscardRecordingJobStore(
      inner: inner,
      onReportDiscarded: markers.markDiscarded,
    );
    currentUser = 'piletero-a';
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

  test('envía el borrador del usuario de la sesión, a su nombre', () async {
    await draftsBox.put('7_1', testDraft(id: '7_1', ownerId: 'piletero-a'));

    final result = await repo.enqueue('7_1');

    expect(result.isSuccess, isTrue);
    expect((await inner.list()).map((j) => j.ownerId), everyElement('piletero-a'));
  });

  test('el borrador de A no sale a nombre de B: no encola nada', () async {
    await draftsBox.put('7_1', testDraft(id: '7_1', ownerId: 'piletero-a'));
    currentUser = 'piletero-b';

    final result = await repo.enqueue('7_1');

    expect(result.isFailure, isTrue);
    expect(await inner.list(), isEmpty);
    expect(draftsBox.get('7_1')!.ownerId, 'piletero-a');
  });
}
