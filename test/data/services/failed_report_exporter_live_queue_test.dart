// test/data/services/failed_report_exporter_live_queue_test.dart
//
// SYNC-08 (D-15): un reporte `failed` de la cola viva aparece en el exportador
// de fallidos y sale en el ZIP, con sus fotos.
//
// La cola es un repositorio en memoria (`exporter_queue_support.dart`): el real
// lee el almacén del motor. El «Reintentar» (T-14) lo prueba el motor.

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/report_datasource.dart';
import 'package:gpg/data/services/failed_report_exporter.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

import 'exporter_queue_support.dart';

class MockReportLocalDataSource extends Mock implements ReportLocalDataSource {}

void main() {
  late Directory tempDir;
  late Box<ReportDraftModel> draftsBox;
  late InMemoryQueueRepository repository;
  late MockReportLocalDataSource reportDataSource;
  late Directory exportDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('exporter_live_queue_');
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
  });

  setUp(() async {
    reportDataSource = MockReportLocalDataSource();
    when(
      () => reportDataSource.getReporteImagenes(any()),
    ).thenAnswer((_) async => []);

    draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    await draftsBox.clear();

    repository = InMemoryQueueRepository();
    exportDir = await Directory.systemTemp.createTemp('exporter_live_out_');
  });

  tearDown(() async {
    if (draftsBox.isOpen) await draftsBox.close();
    if (await exportDir.exists()) await exportDir.delete(recursive: true);
  });

  tearDownAll(() async {
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  FailedReportExporter buildExporter() => FailedReportExporter(
    queueRepository: repository,
    reportLocalDataSource: reportDataSource,
    draftsBox: draftsBox,
    exportDirectory: exportDir.path,
  );

  group('[SYNC-08] exportador lee la cola viva', () {
    test(
      'un ítem failed de la cola modular aparece en getFailedReports',
      () async {
        final failed = queueItemOf(
          'r_failed',
          status: QueueItemStatus.failed,
          lastError: 'boom',
          attemptCount: 10,
        );
        final pending = queueItemOf('r_pending');
        final done = queueItemOf('r_done', status: QueueItemStatus.completed);
        repository.items.addAll([failed, pending, done]);

        final result = await buildExporter().getFailedReports();

        expect(result.map((i) => i.reporteId), ['r_failed']);
        expect(result.single.errorMessage, 'boom');
        expect(result.single.status, QueueItemStatus.failed);
      },
    );

    test(
      'getNonCompletedReports incluye pendientes, en proceso y fallidos',
      () async {
        repository.items.addAll([
          queueItemOf('a'),
          queueItemOf('b', status: QueueItemStatus.uploading),
          queueItemOf('c', status: QueueItemStatus.failed),
          queueItemOf('d', status: QueueItemStatus.completed),
        ]);

        final result = await buildExporter().getNonCompletedReports();

        expect(result.map((i) => i.reporteId).toSet(), {'a', 'b', 'c'});
      },
    );

    test(
      'exportAllFailed arma el ZIP con el error y las fotos del payload',
      () async {
        final foto = File('${exportDir.path}/foto.jpg');
        await foto.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0]);
        final failed = queueItemOf(
          'r_zip',
          status: QueueItemStatus.failed,
          lastError: 'ServerFailure: 500',
          attemptCount: 10,
          fotos: [foto.path],
        );
        repository.items.add(failed);

        final result = await buildExporter().exportAllFailed();

        expect(result.exportedCount, 1);
        expect(result.failedCount, 0);
        final archive = ZipDecoder().decodeBytes(
          await File(result.zipPath).readAsBytes(),
        );
        final names = archive.files.map((f) => f.name).toList();
        expect(names.any((n) => n.endsWith('report_data.json')), isTrue);
        expect(names.any((n) => n.contains('images/')), isTrue);
        final log = archive.files.firstWhere(
          (f) => f.name.endsWith('error_log.txt'),
        );
        expect(
          String.fromCharCodes(log.content as List<int>),
          contains('ServerFailure: 500'),
        );
      },
    );

    test(
      'exportAllFailed sin fallidos en la cola viva lanza StateError',
      () async {
        final pending = queueItemOf('solo_pendiente');
        repository.items.add(pending);

        expect(buildExporter().exportAllFailed(), throwsA(isA<StateError>()));
      },
    );
  });
}
