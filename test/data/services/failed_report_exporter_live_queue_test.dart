// test/data/services/failed_report_exporter_live_queue_test.dart
//
// SYNC-08 (D-15, D-14):
// - un ítem `failed` de la cola modular (la viva) aparece en el exportador de
//   fallidos y sale en el ZIP, con sus fotos;
// - T-14: después de «Reintentar» el ítem no muestra el error anterior ni la
//   espera del reintento previo.
//
// Usa Hive real (dir temporal) y el mapeo real de la cola viva, sin cola
// legado. `QueueRepositoryImpl` no compila en test (arrastra workmanager_apple),
// así que el repositorio de la prueba es un fake mínimo sobre el mismo box.

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/report_datasource.dart';
import 'package:gpg/data/repositories/report_queue_mapping.dart';
import 'package:gpg/data/services/failed_report_exporter.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/hive_config.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';

/// Repositorio mínimo sobre el box de la cola viva, con el mismo mapeo que usa
/// `QueueRepositoryImpl`.
class LiveQueueRepository extends Fake implements QueueRepository {
  LiveQueueRepository(this.box);
  final Box<ReportQueueItem> box;

  @override
  Future<Result<List<QueueItem>, Failure>> getQueueItems() async =>
      Result.success(box.values.map(mapReportQueueItemToDomain).toList());

  @override
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(
    String reporteId,
  ) async {
    for (final item in box.values) {
      if (item.reporteLocalId == reporteId) {
        return Result.success(mapReportQueueItemToDomain(item));
      }
    }
    return const Result.success(null);
  }
}

class MockReportLocalDataSource extends Mock implements ReportLocalDataSource {}

ReportQueueItem _item(
  String reporteId, {
  QueueStatus status = QueueStatus.pending,
  List<String> fotos = const [],
  String? lastError,
  DateTime? nextRetryAt,
  int attemptCount = 0,
}) {
  final payload = ReportUploadPayload(
    localId: reporteId,
    piscinaId: 'p1',
    cuentaId: 'c1',
    fechaVisita: DateTime(2026, 12, 18),
    mediciones: const [],
    tareas: const [],
    productos: const [],
    fotosPaths: fotos,
  ).serialize();
  return ReportQueueItem.fromDraft(
    reporteLocalId: reporteId,
    piscinaId: 'p1',
    cuentaId: 'c1',
    fechaVisita: DateTime(2026, 12, 18),
    payload: payload,
    imagePaths: fotos,
  ).copyWith(
    status: status,
    lastError: lastError,
    nextRetryAt: nextRetryAt,
    attemptCount: attemptCount,
  );
}

void main() {
  late Directory tempDir;
  late Box<ReportDraftModel> draftsBox;
  late Box<ReportQueueItem> reportQueueBox;
  late LiveQueueRepository repository;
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
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(70)) {
      Hive.registerAdapter(ReportQueueItemAdapter());
    }
  });

  setUp(() async {
    reportDataSource = MockReportLocalDataSource();
    when(
      () => reportDataSource.getReporteImagenes(any()),
    ).thenAnswer((_) async => []);

    draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    reportQueueBox = await Hive.openBox<ReportQueueItem>(HiveBoxes.reportQueue);
    await draftsBox.clear();
    await reportQueueBox.clear();

    repository = LiveQueueRepository(reportQueueBox);
    exportDir = await Directory.systemTemp.createTemp('exporter_live_out_');
  });

  tearDown(() async {
    if (draftsBox.isOpen) await draftsBox.close();
    if (reportQueueBox.isOpen) await reportQueueBox.close();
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
        final failed = _item(
          'r_failed',
          status: QueueStatus.failed,
          lastError: 'boom',
          attemptCount: 10,
        );
        final pending = _item('r_pending');
        final done = _item('r_done', status: QueueStatus.completed);
        for (final i in [failed, pending, done]) {
          await reportQueueBox.put(i.clientLocalId, i);
        }

        final result = await buildExporter().getFailedReports();

        expect(result.map((i) => i.reporteId), ['r_failed']);
        expect(result.single.errorMessage, 'boom');
        expect(result.single.status, QueueItemStatus.failed);
      },
    );

    test(
      'getNonCompletedReports incluye pendientes, en proceso y fallidos',
      () async {
        for (final i in [
          _item('a'),
          _item('b', status: QueueStatus.processing),
          _item('c', status: QueueStatus.failed),
          _item('d', status: QueueStatus.completed),
        ]) {
          await reportQueueBox.put(i.clientLocalId, i);
        }

        final result = await buildExporter().getNonCompletedReports();

        expect(result.map((i) => i.reporteId).toSet(), {'a', 'b', 'c'});
      },
    );

    test(
      'exportAllFailed arma el ZIP con el error y las fotos del payload',
      () async {
        final foto = File('${exportDir.path}/foto.jpg');
        await foto.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0]);
        final failed = _item(
          'r_zip',
          status: QueueStatus.failed,
          lastError: 'ServerFailure: 500',
          attemptCount: 10,
          fotos: [foto.path],
        );
        await reportQueueBox.put(failed.clientLocalId, failed);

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
        final pending = _item('solo_pendiente');
        await reportQueueBox.put(pending.clientLocalId, pending);

        expect(buildExporter().exportAllFailed(), throwsA(isA<StateError>()));
      },
    );
  });

  group('[SYNC-08] T-14 «Reintentar» limpia el error y la espera', () {
    test('resetForRetry deja pending sin error, sin espera y sin intentos',
        () async {
      final failed = _item(
        'r_retry',
        status: QueueStatus.failed,
        lastError: 'Timeout',
        nextRetryAt: DateTime.now().add(const Duration(hours: 1)),
        attemptCount: 7,
      ).copyWith(processingStartedAt: DateTime.now());
      await reportQueueBox.put(failed.clientLocalId, failed);

      // Lo mismo que hace `QueueRepositoryImpl.retry` antes de guardar.
      await reportQueueBox.put(
        failed.clientLocalId,
        reportQueueBox.get(failed.clientLocalId)!.resetForRetry(),
      );

      final after = reportQueueBox.get(failed.clientLocalId)!;
      expect(after.status, QueueStatus.pending);
      expect(after.lastError, isNull);
      expect(after.nextRetryAt, isNull);
      expect(after.processingStartedAt, isNull);
      expect(after.attemptCount, 0);

      // Lo que ve la pantalla de debug tampoco trae el error anterior.
      final shown = (await repository.getQueueItems()).value.single;
      expect(shown.errorMessage, isNull);
      expect(shown.status, QueueItemStatus.pending);
    });

    test('resetForRetry persiste en disco sin el error (se relee del box)',
        () async {
      final failed = _item('r_disk',
          status: QueueStatus.failed, lastError: 'Boom', attemptCount: 3);
      await reportQueueBox.put(failed.clientLocalId, failed);
      await reportQueueBox.put(failed.clientLocalId, failed.resetForRetry());
      await reportQueueBox.close();

      reportQueueBox =
          await Hive.openBox<ReportQueueItem>(HiveBoxes.reportQueue);
      final reread = reportQueueBox.get(failed.clientLocalId)!;
      expect(reread.lastError, isNull);
      expect(reread.nextRetryAt, isNull);
      expect(reread.status, QueueStatus.pending);
    });

    test('resetForRetry sobre un ítem ya sin error funciona', () {
      final item = _item('r_clean', status: QueueStatus.retrying);
      final reset = item.resetForRetry();
      expect(reset.status, QueueStatus.pending);
      expect(reset.lastError, isNull);
    });

    test('copyWith sin flags conserva error y espera; con flags los borra',
        () {
      final espera = DateTime(2026, 12, 20, 10);
      final base = _item('r_copy',
          status: QueueStatus.retrying, lastError: 'x', nextRetryAt: espera);

      final keep = base.copyWith(status: QueueStatus.pending);
      expect(keep.lastError, 'x');
      expect(keep.nextRetryAt, espera);

      final cleared = base.copyWith(
        clearLastError: true,
        clearNextRetryAt: true,
      );
      expect(cleared.lastError, isNull);
      expect(cleared.nextRetryAt, isNull);
    });
  });
}
