// test/data/services/failed_report_exporter_test.dart
//
// Tests para el servicio de exportación de reportes fallidos.

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

import 'package:gpg/data/datasources/report_datasource.dart';
import 'package:gpg/data/services/failed_report_exporter.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gustagua_core/gustagua_core.dart';

// Mocks
class MockQueueRepository extends Mock implements QueueRepository {}

class MockReportLocalDataSource extends Mock implements ReportLocalDataSource {}

class MockBox extends Mock implements Box<ReportDraftModel> {}

void main() {
  late MockQueueRepository mockQueueRepository;
  late MockReportLocalDataSource mockReportDataSource;
  late MockBox mockDraftsBox;
  late Directory tempDir;
  late FailedReportExporter exporter;

  setUpAll(() {
    registerFallbackValue(QueueItemStatus.pending);
  });

  setUp(() async {
    mockQueueRepository = MockQueueRepository();
    mockReportDataSource = MockReportLocalDataSource();
    mockDraftsBox = MockBox();
    tempDir = await Directory.systemTemp.createTemp('exporter_test_');
    
    exporter = FailedReportExporter(
      queueRepository: mockQueueRepository,
      reportLocalDataSource: mockReportDataSource,
      draftsBox: mockDraftsBox,
      exportDirectory: tempDir.path,
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('[EXPORT] FailedReportExporter', () {
    test('getFailedReports retorna solo items con status failed', () async {
      // Arrange
      final items = [
        QueueItem(
          id: 'q1',
          reporteId: 'r1',
          status: QueueItemStatus.failed,
          createdAt: DateTime.now(),
          errorMessage: 'Error de red',
        ),
        QueueItem(
          id: 'q2',
          reporteId: 'r2',
          status: QueueItemStatus.pending,
          createdAt: DateTime.now(),
        ),
        QueueItem(
          id: 'q3',
          reporteId: 'r3',
          status: QueueItemStatus.completed,
          createdAt: DateTime.now(),
        ),
        QueueItem(
          id: 'q4',
          reporteId: 'r4',
          status: QueueItemStatus.failed,
          createdAt: DateTime.now(),
          errorMessage: 'Timeout',
          attemptCount: 5,
        ),
      ];

      when(() => mockQueueRepository.getQueueItems())
          .thenAnswer((_) async => Result.success(items));

      // Act
      final result = await exporter.getFailedReports();

      // Assert
      expect(result.length, 2);
      expect(result.every((i) => i.status == QueueItemStatus.failed), true);
      expect(result.map((i) => i.id), contains('q1'));
      expect(result.map((i) => i.id), contains('q4'));
    });

    test('exportAllFailed lanza StateError si no hay reportes fallidos', () async {
      // Arrange
      when(() => mockQueueRepository.getQueueItems())
          .thenAnswer((_) async => const Result.success([]));

      // Act & Assert
      expect(
        () => exporter.exportAllFailed(),
        throwsA(isA<StateError>()),
      );
    });

    test('exportReports crea archivo ZIP con estructura correcta', () async {
      // Arrange
      final queueItem = QueueItem(
        id: 'q1',
        reporteId: 'test_report_123',
        status: QueueItemStatus.failed,
        createdAt: DateTime(2026, 1, 23, 10, 30),
        lastAttemptAt: DateTime(2026, 1, 23, 11, 00),
        attemptCount: 3,
        errorMessage: 'NetworkFailure: Sin conexión a internet',
      );

      final draft = ReportDraftModel(
        localId: 'test_report_123',
        piscinaId: 'piscina_1',
        cuentaId: 'cuenta_1',
        fechaVisita: DateTime(2026, 1, 23),
        status: DraftStatus.inProgress,
        createdAt: DateTime(2026, 1, 23, 10, 0),
        updatedAt: DateTime(2026, 1, 23, 10, 30),
        observacionGeneral: 'Observación de prueba',
        estadoPiscina: 3,
        mediciones: [
          DraftMedicionItem(
            medicionTipoId: 1,
            valorNumerico: 7.2,
            medidoAt: DateTime(2026, 1, 23, 10, 15),
          ),
        ],
        tareas: [
          DraftTareaItem(
            tareaId: 'tarea_1',
            completada: true,
            realizadaAt: DateTime(2026, 1, 23, 10, 20),
          ),
        ],
        productos: [],
        fotosPaths: [],
      );

      when(() => mockQueueRepository.getQueueItemByReporte('test_report_123'))
          .thenAnswer((_) async => Result.success(queueItem));
      when(() => mockDraftsBox.get('test_report_123'))
          .thenReturn(draft);
      when(() => mockReportDataSource.getReporteImagenes('test_report_123'))
          .thenAnswer((_) async => []);

      // Act
      final result = await exporter.exportReports(['test_report_123']);

      // Assert
      expect(result.exportedCount, 1);
      expect(result.failedCount, 0);
      expect(result.zipPath, contains('reportes_fallidos_'));
      expect(result.zipPath, endsWith('.zip'));

      // Verificar que el archivo ZIP existe
      final zipFile = File(result.zipPath);
      expect(await zipFile.exists(), true);

      // Verificar contenido del ZIP
      final zipBytes = await zipFile.readAsBytes();
      final archive = ZipDecoder().decodeBytes(zipBytes);

      // Debe tener al menos report_data.json y error_log.txt
      final fileNames = archive.files.map((f) => f.name).toList();
      expect(fileNames.any((n) => n.contains('report_data.json')), true);
      expect(fileNames.any((n) => n.contains('error_log.txt')), true);
    });

    test('exportReports incluye imágenes existentes en el ZIP', () async {
      // Arrange - crear imagen temporal
      final imageFile = File('${tempDir.path}/test_image.jpg');
      await imageFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0]); // JPEG magic bytes

      final queueItem = QueueItem(
        id: 'q1',
        reporteId: 'report_with_image',
        status: QueueItemStatus.failed,
        createdAt: DateTime.now(),
        errorMessage: 'Error al subir imagen',
      );

      when(() => mockQueueRepository.getQueueItemByReporte('report_with_image'))
          .thenAnswer((_) async => Result.success(queueItem));
      when(() => mockDraftsBox.get('report_with_image'))
          .thenReturn(null);
      when(() => mockReportDataSource.getReporteImagenes('report_with_image'))
          .thenAnswer((_) async => [
                ReporteImagen(
                  id: 1,
                  reporteId: 1,
                  url: imageFile.path,
                  createdAt: DateTime.now(),
                ),
              ]);

      // Act
      final result = await exporter.exportReports(['report_with_image']);

      // Assert
      expect(result.exportedCount, 1);

      final zipFile = File(result.zipPath);
      final zipBytes = await zipFile.readAsBytes();
      final archive = ZipDecoder().decodeBytes(zipBytes);

      final fileNames = archive.files.map((f) => f.name).toList();
      expect(fileNames.any((n) => n.contains('images/')), true);
    });

    test('exportReports maneja reportes no encontrados', () async {
      // Arrange
      when(() => mockQueueRepository.getQueueItemByReporte('nonexistent'))
          .thenAnswer((_) async => const Result.success(null));

      // Act
      final result = await exporter.exportReports(['nonexistent']);

      // Assert
      expect(result.exportedCount, 0);
      expect(result.failedCount, 1);
      expect(result.results.first.success, false);
      expect(result.results.first.errorMessage, contains('No se encontró'));
    });

    test('exportReports genera error_log.txt con formato correcto', () async {
      // Arrange
      final queueItem = QueueItem(
        id: 'q1',
        reporteId: 'error_log_test',
        status: QueueItemStatus.failed,
        createdAt: DateTime(2026, 1, 23, 10, 0),
        lastAttemptAt: DateTime(2026, 1, 23, 11, 30),
        attemptCount: 5,
        errorMessage: 'ServerFailure: Error 500 - Internal Server Error',
      );

      when(() => mockQueueRepository.getQueueItemByReporte('error_log_test'))
          .thenAnswer((_) async => Result.success(queueItem));
      when(() => mockDraftsBox.get('error_log_test'))
          .thenReturn(null);
      when(() => mockReportDataSource.getReporteImagenes('error_log_test'))
          .thenAnswer((_) async => []);

      // Act
      final result = await exporter.exportReports(['error_log_test']);

      // Assert
      final zipFile = File(result.zipPath);
      final zipBytes = await zipFile.readAsBytes();
      final archive = ZipDecoder().decodeBytes(zipBytes);

      final errorLogFile = archive.files.firstWhere(
        (f) => f.name.contains('error_log.txt'),
      );

      final content = String.fromCharCodes(errorLogFile.content as List<int>);
      
      // Verificar contenido del log
      expect(content, contains('LOG DE ERRORES'));
      expect(content, contains('error_log_test'));
      expect(content, contains('Total intentos: 5'));
      expect(content, contains('ServerFailure'));
    });
  });

  group('[EXPORT] ErrorLogEntry', () {
    test('toLogLine genera formato correcto', () {
      final entry = ErrorLogEntry(
        timestamp: DateTime(2026, 1, 23, 14, 30, 45),
        attemptCount: 3,
        errorMessage: 'NetworkFailure: Timeout',
        status: 'failed',
      );

      final logLine = entry.toLogLine();

      expect(logLine, contains('2026-01-23 14:30:45'));
      expect(logLine, contains('Intento #3'));
      expect(logLine, contains('failed'));
      expect(logLine, contains('NetworkFailure: Timeout'));
    });

    test('toJson serializa correctamente', () {
      final entry = ErrorLogEntry(
        timestamp: DateTime(2026, 1, 23, 14, 30, 45),
        attemptCount: 2,
        errorMessage: 'Test error',
        status: 'pending',
      );

      final json = entry.toJson();

      expect(json['timestamp'], '2026-01-23T14:30:45.000');
      expect(json['attempt_count'], 2);
      expect(json['error_message'], 'Test error');
      expect(json['status'], 'pending');
    });
  });

  group('[EXPORT] ExportedReportData', () {
    test('toJson incluye todos los campos del draft', () {
      final queueItem = QueueItem(
        id: 'q1',
        reporteId: 'r1',
        status: QueueItemStatus.failed,
        createdAt: DateTime(2026, 1, 23),
        attemptCount: 2,
        errorMessage: 'Error',
      );

      final draft = ReportDraftModel(
        localId: 'r1',
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: DateTime(2026, 1, 23),
        status: DraftStatus.inProgress,
        createdAt: DateTime(2026, 1, 23),
        updatedAt: DateTime(2026, 1, 23),
        observacionGeneral: 'Obs',
        estadoPiscina: 4,
        mediciones: [
          DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.5),
        ],
      );

      final data = ExportedReportData(
        reporteId: 'r1',
        draft: draft,
        queueItem: queueItem,
        imagePaths: ['/path/to/image.jpg'],
        errorLog: [],
      );

      final json = data.toJson();

      expect(json['reporte_id'], 'r1');
      expect(json['draft'], isNotNull);
      expect(json['draft']['piscina_id'], 'p1');
      expect(json['draft']['observacion_general'], 'Obs');
      expect(json['draft']['estado_piscina'], 4);
      expect(json['draft']['mediciones'], isA<List>());
      expect(json['image_paths'], contains('/path/to/image.jpg'));
      expect(json['exported_at'], isNotNull);
    });

    test('toJson maneja draft null', () {
      final queueItem = QueueItem(
        id: 'q1',
        reporteId: 'r1',
        status: QueueItemStatus.failed,
        createdAt: DateTime(2026, 1, 23),
      );

      final data = ExportedReportData(
        reporteId: 'r1',
        draft: null,
        queueItem: queueItem,
        imagePaths: [],
        errorLog: [],
      );

      final json = data.toJson();

      expect(json['draft'], isNull);
      expect(json['reporte_id'], 'r1');
    });
  });
}
