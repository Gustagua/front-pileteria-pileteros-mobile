// test/data/services/failed_report_exporter_qa_test.dart
//
// QA de #26 (SYNC-08): casos de uso real del exportador de fallidos y de
// «Reintentar» sobre la cola viva, más allá de los tests del implementador:
// textos con tildes/emoji, fotos faltantes, payload ilegible, fallo de lectura
// de la cola, «Reintentar» en lote y que no se pierda ningún dato del ítem.
//
// Hive real en dir temporal; repositorio fake sobre el box (QueueRepositoryImpl
// no compila en test por workmanager_apple).

import 'dart:convert';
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
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';

class _LiveQueueRepository extends Fake implements QueueRepository {
  _LiveQueueRepository(this.box);
  final Box<ReportQueueItem> box;

  /// Si no es null, toda lectura falla con este mensaje.
  String? failWith;

  @override
  Future<Result<List<QueueItem>, Failure>> getQueueItems() async {
    if (failWith != null) {
      return Result.failure(CacheFailure(message: failWith!));
    }
    return Result.success(box.values.map(mapReportQueueItemToDomain).toList());
  }

  @override
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(
    String reporteId,
  ) async {
    if (failWith != null) {
      return Result.failure(CacheFailure(message: failWith!));
    }
    for (final item in box.values) {
      if (item.reporteLocalId == reporteId) {
        return Result.success(mapReportQueueItemToDomain(item));
      }
    }
    return const Result.success(null);
  }
}

class _MockReportLocalDataSource extends Mock
    implements ReportLocalDataSource {}

ReportQueueItem _item(
  String reporteId, {
  QueueStatus status = QueueStatus.pending,
  List<String> fotos = const [],
  String? lastError,
  DateTime? nextRetryAt,
  int attemptCount = 0,
  String? payloadOverride,
  String? observacion,
}) {
  final payload =
      payloadOverride ??
      ReportUploadPayload(
        localId: reporteId,
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: DateTime(2026, 12, 18),
        mediciones: const [],
        tareas: const [],
        productos: const [],
        fotosPaths: fotos,
        observacionGeneral: observacion,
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

String _text(ArchiveFile f) => utf8.decode(f.content as List<int>);

void main() {
  late Directory tempDir;
  late Box<ReportDraftModel> draftsBox;
  late Box<ReportQueueItem> queueBox;
  late _LiveQueueRepository repository;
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
    reg(64, QueueStatusAdapter());
    reg(70, ReportQueueItemAdapter());
  });

  setUp(() async {
    reportDataSource = _MockReportLocalDataSource();
    when(
      () => reportDataSource.getReporteImagenes(any()),
    ).thenAnswer((_) async => []);
    draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    queueBox = await Hive.openBox<ReportQueueItem>(HiveBoxes.reportQueue);
    await draftsBox.clear();
    await queueBox.clear();
    repository = _LiveQueueRepository(queueBox);
    exportDir = await Directory.systemTemp.createTemp('exporter_qa_out_');
  });

  tearDown(() async {
    if (draftsBox.isOpen) await draftsBox.close();
    if (queueBox.isOpen) await queueBox.close();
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

  Future<void> put(ReportQueueItem i) => queueBox.put(i.clientLocalId, i);

  Future<Archive> unzip(ExportResult r) async =>
      ZipDecoder().decodeBytes(await File(r.zipPath).readAsBytes());

  group('[QA #26] contenido del ZIP con texto en español', () {
    test(
      'error_log.txt y report_data.json salen completos y legibles con tildes y emoji',
      () async {
        const error = 'No se pudo subir la fotografía: sesión vencida 🙁';
        await put(
          _item(
            'r_tildes',
            status: QueueStatus.failed,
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
          _item(
            'r_sin_foto',
            status: QueueStatus.failed,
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
        _item(
          'r_payload_roto',
          status: QueueStatus.failed,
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
          _item(
            'r_dup',
            status: QueueStatus.failed,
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
      'un ítem en reintento automático (retrying) sale con los fallidos',
      () async {
        await put(
          _item(
            'r_retrying',
            status: QueueStatus.retrying,
            lastError: 'Timeout',
            attemptCount: 2,
            nextRetryAt: DateTime.now().add(const Duration(minutes: 5)),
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
        await put(_item('r_x', status: QueueStatus.failed, lastError: 'x'));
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
        await put(_item('r_y', status: QueueStatus.failed, lastError: 'y'));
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
        await put(_item('ok', status: QueueStatus.completed));
        await put(_item('pend'));
        await put(_item('mal', status: QueueStatus.failed, lastError: 'e'));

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

  group('[QA #26] «Reintentar»: casos límite', () {
    test(
      'reintentar en lote deja todos los fallidos pendientes y sin error',
      () async {
        for (var n = 0; n < 5; n++) {
          await put(
            _item(
              'lote_$n',
              status: n.isEven ? QueueStatus.failed : QueueStatus.retrying,
              lastError: 'Error $n',
              attemptCount: 10,
              nextRetryAt: DateTime.now().add(Duration(minutes: n + 1)),
            ),
          );
        }

        // Lo que hace la pantalla: reintentar todo lo que se ve como «fallido».
        final failed = (await repository.getQueueItems()).value;
        for (final q in failed.where(
          (i) => i.status == QueueItemStatus.failed,
        )) {
          final item = queueBox.get(q.id)!;
          await queueBox.put(q.id, item.resetForRetry());
        }

        final shown = (await repository.getQueueItems()).value;
        expect(shown, hasLength(5));
        for (final i in shown) {
          expect(i.status, QueueItemStatus.pending);
          expect(i.errorMessage, isNull);
          expect(i.attemptCount, 0);
        }
      },
    );

    test(
      '«Reintentar» no pierde los datos del reporte (payload, fotos, remoteId)',
      () async {
        final original =
            _item(
                'r_datos',
                status: QueueStatus.failed,
                lastError: 'boom',
                attemptCount: 10,
                fotos: ['/tmp/a.jpg', '/tmp/b.jpg'],
              )
              ..remoteId = 'remoto-123'
              ..imageUrls = ['https://x/a.jpg']
              ..missingPhotoPaths = ['/tmp/b.jpg'];
        final reset = original.resetForRetry();

        expect(reset.clientLocalId, original.clientLocalId);
        expect(reset.reporteLocalId, 'r_datos');
        expect(reset.payload, original.payload);
        expect(reset.imagePaths, ['/tmp/a.jpg', '/tmp/b.jpg']);
        expect(reset.remoteId, 'remoto-123');
        expect(reset.imageUrls, ['https://x/a.jpg']);
        expect(reset.missingPhotoPaths, ['/tmp/b.jpg']);
        expect(reset.createdAt, original.createdAt);
        expect(reset.maxAttempts, original.maxAttempts);
      },
    );

    test(
      'si vuelve a fallar tras «Reintentar», se muestra el error nuevo (no vacío ni el viejo)',
      () async {
        final failed = _item(
          'r_otra_vez',
          status: QueueStatus.failed,
          lastError: 'Error viejo',
          attemptCount: 10,
        );
        final retried = failed.resetForRetry();
        expect(retried.lastError, isNull);

        final failedAgain = retried.copyWith(
          status: QueueStatus.failed,
          attemptCount: 1,
          lastError: 'Error nuevo',
        );
        await put(failedAgain);

        final shown = (await repository.getQueueItems()).value.single;
        expect(shown.errorMessage, 'Error nuevo');
        expect(shown.attemptCount, 1);
      },
    );

    test('«Reintentar» dos veces seguidas es inocuo (reentrada)', () {
      final failed = _item(
        'r_dos',
        status: QueueStatus.failed,
        lastError: 'x',
        attemptCount: 4,
      );
      final twice = failed.resetForRetry().resetForRetry();
      expect(twice.status, QueueStatus.pending);
      expect(twice.lastError, isNull);
      expect(twice.attemptCount, 0);
    });

    test(
      'lo que muestra la pantalla de un ítem reintentado pasa por el exportador sin error viejo',
      () async {
        final failed = _item(
          'r_exp',
          status: QueueStatus.failed,
          lastError: 'Error viejo',
          attemptCount: 3,
        );
        await put(failed);
        await put(failed.resetForRetry());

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
