import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/repositories/queue_repository_impl.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/hive_config.dart';
import 'package:gpg/infra/sync/immediate_sync_scheduler.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';

class MockBackgroundSyncService extends Mock implements ImmediateSyncScheduler {}

void main() {
  late Directory tempDir;
  late Box<ReportDraftModel> draftsBox;
  late Box<ReportQueueItem> reportQueueBox;
  late QueueRepositoryImpl repository;
  late MockBackgroundSyncService backgroundSyncService;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('queue_refresh_test_');
    Hive.init(tempDir.path);

    if (!Hive.isAdapterRegistered(10)) {
      Hive.registerAdapter(ReportDraftModelAdapter());
    }
    if (!Hive.isAdapterRegistered(11)) {
      Hive.registerAdapter(DraftPropiedadItemAdapter());
    }
    if (!Hive.isAdapterRegistered(12)) {
      Hive.registerAdapter(DraftTareaItemAdapter());
    }
    if (!Hive.isAdapterRegistered(13)) {
      Hive.registerAdapter(DraftProductoItemAdapter());
    }
    if (!Hive.isAdapterRegistered(14)) {
      Hive.registerAdapter(DraftMedicionItemAdapter());
    }
    if (!Hive.isAdapterRegistered(19)) {
      Hive.registerAdapter(DraftStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(70)) {
      Hive.registerAdapter(ReportQueueItemAdapter());
    }
  });

  setUp(() async {
    backgroundSyncService = MockBackgroundSyncService();
    when(() => backgroundSyncService.scheduleImmediateSync())
        .thenAnswer((_) async {});

    draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    reportQueueBox = await Hive.openBox<ReportQueueItem>(HiveBoxes.reportQueue);

    await draftsBox.clear();
    await reportQueueBox.clear();

    repository = QueueRepositoryImpl(
      draftsBox: draftsBox,
      reportQueueBox: reportQueueBox,
      backgroundSyncService: backgroundSyncService,
    );
  });

  tearDown(() async {
    if (draftsBox.isOpen) await draftsBox.close();
    if (reportQueueBox.isOpen) await reportQueueBox.close();
  });

  tearDownAll(() async {
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('[QUEUE] refreshFromDisk', () {
    test('reabre el box y ve datos persistidos en disco', () async {
      // Simular que otra instancia/isolate persiste cambios en disco.
      await reportQueueBox.close();

      final externalWriter = await Hive.openBox<ReportQueueItem>(
        HiveBoxes.reportQueue,
      );
      final externalItem = ReportQueueItem.fromDraft(
        reporteLocalId: 'ext_1',
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: DateTime.now(),
        payload: '{}',
        imagePaths: const [],
      );
      await externalWriter.put(externalItem.clientLocalId, externalItem);
      await externalWriter.flush();
      await externalWriter.close();

      final refreshResult = await repository.refreshFromDisk();
      expect(refreshResult.isSuccess, isTrue);

      final statsResult = await repository.getQueueStats();
      expect(statsResult.isSuccess, isTrue);
      expect(statsResult.value.values.fold<int>(0, (a, b) => a + b), 1);
    });
  });
}
