// test/data/services/failed_report_exporter_qa_test.dart
//
// QA de #26 (SYNC-08): casos de uso real del exportador de fallidos sobre la
// cola viva, más allá de los tests del implementador: textos con tildes/emoji,
// fotos faltantes, payload ilegible, fallo de lectura de la cola y qué reportes
// salen en el ZIP.
//
// La cola es un repositorio en memoria (`exporter_queue_support.dart`): el real
// lee el almacén del motor. El «Reintentar» lo prueba el motor
// (`test/infra/sync/runtime/`).

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/report_datasource.dart';
import 'package:gpg/data/services/failed_report_exporter.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

import 'exporter_queue_support.dart';

class _MockReportLocalDataSource extends Mock
    implements ReportLocalDataSource {}

String _text(ArchiveFile f) => utf8.decode(f.content as List<int>);

void main() {
  late Directory tempDir;
  late Box<ReportDraftModel> draftsBox;
  late InMemoryQueueRepository repository;
  late _MockReportLocalDataSource reportDataSource;
  late Directory exportDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('exporter_qa_');
    Hive.init(tempDir.path);
    void reg<T>(int id, TypeAdapter<T> a) {
      if (!Hive.isAdapterRegistered(id)) Hive.registerAdapter(a);
    }

    reg(10, ReportDraftModelAdapter());
    reg(11, DraftPropiedadItemAdapter());
    reg(12, DraftTareaItemAdapter());
    reg(13, DraftProductoItemAdapter());
    reg(14, DraftMedicionItemAdapter());
    reg(19, DraftStatusAdapter());
  });

  setUp(() async {
    reportDataSource = _MockReportLocalDataSource();
    when(
      () => reportDataSource.getReporteImagenes(any()),
    ).thenAnswer((_) async => []);
    draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    await draftsBox.clear();
    repository = InMemoryQueueRepository();
    exportDir = await Directory.systemTemp.createTemp('exporter_qa_out_');
  });

  tearDown(() async {
    if (draftsBox.isOpen) await draftsBox.close();
    if (await exportDir.exists()) await exportDir.delete(recursive: true);
  });

  tearDownAll(() async {
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  FailedReportExporter build() => FailedReportExporter(
    queueRepository: repository,
    reportLocalDataSource: reportDataSource,
    draftsBox: draftsBox,
    exportDirectory: exportDir.path,
  );

  Future<void> put(QueueItem i) async => repository.items.add(i);

  Future<Archive> unzip(ExportResult r) async =>
      ZipDecoder().decodeBytes(await File(r.zipPath).readAsBytes());

  group('[QA #26] contenido del ZIP con texto en español', () {
    test(
      'error_log.txt y report_data.json salen completos y legibles con tildes y emoji',
      () async {
        const error = 'No se pudo subir la fotografía: sesión vencida 🙁';
        await put(
          queueItemOf(
            'r_tildes',
            status: QueueItemStatus.failed,
            lastError: error,
            attemptCount: 10,
            observacion: 'Agua verdosa, revisión del clorinador ñandú',
          ),
        );

        final result = await build().exportAllFailed();
        final archive = await unzip(result);

        final log = archive.files.firstWhere(
          (f) => f.name.endsWith('error_log.txt'),
        );
        final logText = _text(log);
        expect(logText, contains(error));
        // El pie del archivo existe: el texto no quedó cortado.
        expect(logText.trimRight(), endsWith('═' * 59));

        final json = archive.files.firstWhere(
          (f) => f.name.endsWith('report_data.json'),
        );
        final decoded = jsonDecode(_text(json)) as Map<String, dynamic>;
        expect(decoded, isNotEmpty);
        expect(_text(json), contains(error));
      },
    );
  });

  group('[QA #26] exportación: casos límite', () {
    test(
      'foto del payload que ya no existe en disco no rompe la exportación',
      () async {
        await put(
          queueItemOf(
            'r_sin_foto',
            status: QueueItemStatus.failed,
            lastError: 'boom',
            fotos: ['${exportDir.path}/no_existe.jpg'],
          ),
        );

        final result = await build().exportAllFailed();

        expect(result.exportedCount, 1);
        expect(result.failedCount, 0);
        final archive = await unzip(result);
        expect(archive.files.any((f) => f.name.contains('images/')), isFalse);
      },
    );

    test('payload ilegible no impide exportar el reporte', () async {
      await put(
        queueItemOf(
          'r_payload_roto',
          status: QueueItemStatus.failed,
          lastError: 'boom',
          payloadOverride: '{esto no es json',
        ),
      );

      final result = await build().exportAllFailed();

      expect(result.exportedCount, 1);
      expect(result.failedCount, 0);
    });

    test(
      'la misma foto en el borrador y en el payload sale una sola vez',
      () async {
        final foto = File('${exportDir.path}/dup.jpg');
        await foto.writeAsBytes([1, 2, 3, 4]);
        when(() => reportDataSource.getReporteImagenes('r_dup')).thenAnswer(
          (_) async => [
            ReporteImagen(
              id: 1,
              reporteId: 1,
              url: foto.path,
              createdAt: DateTime(2026, 12, 18),
            ),
          ],
        );
        await put(
          queueItemOf(
            'r_dup',
            status: QueueItemStatus.failed,
            lastError: 'boom',
            fotos: [foto.path],
          ),
        );

        final result = await build().exportAllFailed();
        final archive = await unzip(result);

        expect(
          archive.files.where((f) => f.name.contains('images/')).length,
          1,
        );
      },
    );

    test(
      'un ítem en espera de reintento (se ve como fallido) sale con los fallidos',
      () async {
        await put(
          queueItemOf(
            'r_retrying',
            status: QueueItemStatus.failed,
            lastError: 'Timeout',
            attemptCount: 2,
          ),
        );

        final failed = await build().getFailedReports();

        expect(failed.map((i) => i.reporteId), ['r_retrying']);
        expect(failed.single.errorMessage, 'Timeout');
      },
    );

    test(
      'si la cola no se puede leer, el exportador avisa con un StateError claro',
      () async {
        await put(queueItemOf('r_x', status: QueueItemStatus.failed, lastError: 'x'));
        repository.failWith = 'box cerrado';

        await expectLater(
          build().exportAllFailed(),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains('cola'), contains('box cerrado')),
            ),
          ),
        );
      },
    );

    test(
      'si la cola falla en medio de la exportación, el reporte cuenta como no exportado',
      () async {
        await put(queueItemOf('r_y', status: QueueItemStatus.failed, lastError: 'y'));
        final exporter = build();
        // Lectura inicial OK, luego la cola falla al juntar los datos del reporte.
        final ids = (await exporter.getFailedReports()).map((i) => i.reporteId);
        repository.failWith = 'box cerrado';

        final result = await exporter.exportReports(ids.toList());

        expect(result.exportedCount, 0);
        expect(result.failedCount, 1);
        expect(result.results.single.success, isFalse);
      },
    );

    test(
      'exportar fallidos no incluye a los pendientes ni a los completados',
      () async {
        await put(queueItemOf('ok', status: QueueItemStatus.completed));
        await put(queueItemOf('pend'));
        await put(queueItemOf('mal', status: QueueItemStatus.failed, lastError: 'e'));

        final result = await build().exportAllFailed();

        expect(result.exportedCount, 1);
        final archive = await unzip(result);
        expect(
          archive.files.any((f) => f.name.contains('reporte_mal')),
          isTrue,
        );
        expect(
          archive.files.any((f) => f.name.contains('reporte_pend')),
          isFalse,
        );
        expect(
          archive.files.any((f) => f.name.contains('reporte_ok')),
          isFalse,
        );
      },
    );
  });

  group('[QA #26] «Reintentar»: lo que sale en el ZIP', () {
    test(
      'un ítem reintentado (sin error) pasa por el exportador sin error viejo',
      () async {
        await put(queueItemOf('r_exp', attemptCount: 0));

        final result = await build().exportAllNonCompleted();
        final archive = await unzip(result);
        final log = _text(
          archive.files.firstWhere((f) => f.name.endsWith('error_log.txt')),
        );

        expect(log, isNot(contains('Error viejo')));
        expect(log, contains('Sin errores registrados.'));
      },
    );
  });
}
