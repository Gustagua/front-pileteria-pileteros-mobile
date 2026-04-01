// test/data/repositories/queue_repository_impl_test.dart
//
// Tests para QueueRepositoryImpl.
//
// v2.0: El repositorio SOLO maneja encolar/consultar/gestionar.
// El procesamiento real lo hace BackgroundSyncService (WorkManager).
// Los tests de procesamiento están en background_sync_service_test.dart.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/queue_datasource.dart';
import 'package:gpg/data/repositories/queue_repository_impl.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/background_sync_service.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';

// ════════════════════════════════════════════════════════════════════════════
// MOCKS
// ════════════════════════════════════════════════════════════════════════════

class MockQueueLocalDataSource extends Mock implements QueueLocalDataSource {}

class MockDraftsBox extends Mock implements Box<ReportDraftModel> {}

class MockReportQueueBox extends Mock implements Box<ReportQueueItem> {}

class MockBackgroundSyncService extends Mock implements BackgroundSyncService {}

class TestLogger implements LoggerPort {
  final List<String> debugLogs = [];
  final List<String> infoLogs = [];
  final List<String> warnLogs = [];
  final List<String> errorLogs = [];

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) {
    debugLogs.add(message);
  }

  @override
  void info(String message, {Map<String, dynamic>? ctx}) {
    infoLogs.add(message);
  }

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) {
    warnLogs.add(message);
  }

  @override
  void error(
    String message, {
    Map<String, dynamic>? ctx,
    Object? exception,
    StackTrace? stackTrace,
  }) {
    errorLogs.add(message);
  }

  void clear() {
    debugLogs.clear();
    infoLogs.clear();
    warnLogs.clear();
    errorLogs.clear();
  }
}

// Fakes para mocktail
class FakeQueueItem extends Fake implements QueueItem {}

class FakeReportQueueItem extends Fake implements ReportQueueItem {}

void main() {
  // Registrar fallback values para mocktail
  setUpAll(() {
    registerFallbackValue(FakeQueueItem());
    registerFallbackValue(FakeReportQueueItem());
    registerFallbackValue(QueueItemStatus.pending);
  });

  late MockQueueLocalDataSource mockQueueDataSource;
  late MockDraftsBox mockDraftsBox;
  late MockReportQueueBox mockReportQueueBox;
  late MockBackgroundSyncService mockBackgroundSyncService;
  late TestLogger testLogger;
  late QueueRepositoryImpl repository;

  setUp(() {
    mockQueueDataSource = MockQueueLocalDataSource();
    mockDraftsBox = MockDraftsBox();
    mockReportQueueBox = MockReportQueueBox();
    mockBackgroundSyncService = MockBackgroundSyncService();
    testLogger = TestLogger();

    repository = QueueRepositoryImpl(
      queueDataSource: mockQueueDataSource,
      draftsBox: mockDraftsBox,
      reportQueueBox: mockReportQueueBox,
      backgroundSyncService: mockBackgroundSyncService,
      logger: testLogger,
    );

    // Defaults — stub flush() and scheduleImmediateSync() BEFORE any() stubs
    // to avoid matcher leak between mock objects.
    when(() => mockDraftsBox.flush()).thenAnswer((_) async {});
    when(() => mockBackgroundSyncService.scheduleImmediateSync())
        .thenAnswer((_) async {});

    // Default: modular box is empty
    when(() => mockReportQueueBox.values).thenReturn([]);
    when(() => mockReportQueueBox.keys).thenReturn([]);
    when(() => mockReportQueueBox.get(any())).thenReturn(null);
    when(() => mockReportQueueBox.containsKey(any())).thenReturn(false);
    when(() => mockReportQueueBox.delete(any())).thenAnswer((_) async {});

    // Default: legacy datasource
    when(() => mockQueueDataSource.getQueueItemById(any()))
        .thenAnswer((_) async => null);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // HELPER FACTORIES
  // ══════════════════════════════════════════════════════════════════════════

  ReportDraftModel createMockDraft(String localId) {
    return ReportDraftModel(
      localId: localId,
      status: DraftStatus.complete,
      piscinaId: 'piscina_1',
      cuentaId: 'cuenta_1',
      fechaVisita: DateTime.now(),
      mediciones: const [],
      tareas: const [],
      productos: const [],
      fotosPaths: const [],
      observacionGeneral: null,
      estadoPiscina: null,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }

  QueueItem createQueueItem(
    String id,
    String reporteId, {
    QueueItemStatus status = QueueItemStatus.pending,
  }) {
    return QueueItem(
      id: id,
      reporteId: reporteId,
      payload: '{"localId":"$reporteId"}',
      status: status,
      createdAt: DateTime.now(),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Consultas', () {
    test('getQueueItems retorna todos los items', () async {
      // Arrange
      final items = [
        createQueueItem('q1', 'r1'),
        createQueueItem('q2', 'r2', status: QueueItemStatus.completed),
      ];
      when(() => mockQueueDataSource.getAllItems())
          .thenAnswer((_) async => items);

      // Act
      final result = await repository.getQueueItems();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, hasLength(2));
    });

    test('getPendingItems retorna solo items pending', () async {
      // Arrange
      final pendingItems = [createQueueItem('q1', 'r1')];
      when(() => mockQueueDataSource.getItemsByStatus(QueueItemStatus.pending))
          .thenAnswer((_) async => pendingItems);

      // Act
      final result = await repository.getPendingItems();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, hasLength(1));
      expect(result.value.first.status, QueueItemStatus.pending);
    });

    test('getQueueItemByReporte retorna item por reporteId', () async {
      // Arrange
      final item = createQueueItem('q1', 'r1');
      when(() => mockQueueDataSource.getQueueItemByReporte('r1'))
          .thenAnswer((_) async => item);

      // Act
      final result = await repository.getQueueItemByReporte('r1');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value?.reporteId, 'r1');
    });

    test('getQueueItemByReporte retorna null si no existe', () async {
      // Arrange
      when(() => mockQueueDataSource.getQueueItemByReporte('nonexistent'))
          .thenThrow(Exception('Not found'));

      // Act
      final result = await repository.getQueueItemByReporte('nonexistent');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isNull);
    });

    test('getQueueStats retorna conteo por status', () async {
      // Arrange
      final stats = {
        QueueItemStatus.pending: 3,
        QueueItemStatus.completed: 5,
        QueueItemStatus.failed: 1,
      };
      when(() => mockQueueDataSource.countByStatus())
          .thenAnswer((_) async => stats);

      // Act
      final result = await repository.getQueueStats();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value[QueueItemStatus.pending], 3);
      expect(result.value[QueueItemStatus.completed], 5);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // ENQUEUE
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Enqueue', () {
    test('enqueue crea nuevo item cuando no existe', () async {
      // Arrange
      final draft = createMockDraft('report_new');
      when(() => mockQueueDataSource.getQueueItemByReporte('report_new'))
          .thenThrow(Exception('Not found'));
      when(() => mockDraftsBox.get('report_new')).thenReturn(draft);
      when(() => mockReportQueueBox.put(any(), any()))
          .thenAnswer((_) async {});
      when(() => mockQueueDataSource.getAllItems()).thenAnswer((_) async => []);

      // Act
      final result = await repository.enqueue('report_new');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value.reporteId, 'report_new');
      expect(result.value.status, QueueItemStatus.pending);

      // Verifica que se guardó en box modular
      verify(() => mockReportQueueBox.put(any(), any())).called(1);

      // Verifica que se programó sync inmediato
      verify(() => mockBackgroundSyncService.scheduleImmediateSync()).called(1);

      // Verifica logs
      expect(testLogger.infoLogs.any((l) => l.contains('enqueued')), isTrue);
    });

    test('enqueue retorna item existente si ya está en cola modular', () async {
      // Arrange
      final existingItem = ReportQueueItem.fromDraft(
        reporteLocalId: 'report_existing',
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: DateTime.now(),
        payload: '{}',
        imagePaths: [],
      );
      when(() => mockReportQueueBox.values).thenReturn([existingItem]);

      // Act
      final result = await repository.enqueue('report_existing');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value.reporteId, 'report_existing');

      // No debería guardar nuevo item
      verifyNever(() => mockReportQueueBox.put(any(), any()));
    });

    test('enqueue retorna item existente si ya está en cola legacy', () async {
      // Arrange
      final existingItem = createQueueItem('q_existing', 'report_existing');
      when(() => mockQueueDataSource.getQueueItemByReporte('report_existing'))
          .thenAnswer((_) async => existingItem);

      // Act
      final result = await repository.enqueue('report_existing');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value.id, 'q_existing');

      // No debería guardar nuevo item
      verifyNever(() => mockReportQueueBox.put(any(), any()));
    });

    test('enqueue falla si draft no existe', () async {
      // Arrange
      when(() => mockQueueDataSource.getQueueItemByReporte('nonexistent'))
          .thenThrow(Exception('Not found'));
      when(() => mockDraftsBox.get('nonexistent')).thenReturn(null);

      // Act
      final result = await repository.enqueue('nonexistent');

      // Assert
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NotFoundFailure>());
    });

    test('enqueue serializa correctamente el payload', () async {
      // Arrange
      final draft = ReportDraftModel(
        localId: 'r1',
        status: DraftStatus.complete,
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: DateTime(2026, 1, 25),
        mediciones: [
          DraftMedicionItem(
            medicionTipoId: 1,
            valorNumerico: 7.2,
          ),
        ],
        tareas: [
          DraftTareaItem(
            tareaId: 't1',
            completada: true,
          ),
        ],
        productos: [
          DraftProductoItem(
            productoId: 'prod1',
            cantidad: 2.5,
            unidadMedidaId: 'kg',
          ),
        ],
        fotosPaths: ['/path/to/img1.jpg'],
        observacionGeneral: 'Todo OK',
        estadoPiscina: 1,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      when(() => mockQueueDataSource.getQueueItemByReporte('r1'))
          .thenThrow(Exception('Not found'));
      when(() => mockDraftsBox.get('r1')).thenReturn(draft);

      ReportQueueItem? savedItem;
      when(() => mockReportQueueBox.put(any(), any()))
          .thenAnswer((invocation) async {
        savedItem = invocation.positionalArguments[1] as ReportQueueItem;
      });
      when(() => mockQueueDataSource.getAllItems()).thenAnswer((_) async => []);

      // Act
      await repository.enqueue('r1');

      // Assert
      expect(savedItem, isNotNull);
      expect(savedItem!.payload, contains('"localId":"r1"'));
      expect(savedItem!.payload, contains('"piscinaId":"p1"'));
      expect(savedItem!.payload, contains('"medicionTipoId":1'));
      expect(savedItem!.payload, contains('"valorNumerico":7.2'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // RETRY
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Retry', () {
    test('retry marca item como pending y programa sync', () async {
      // Arrange
      final item = createQueueItem('q1', 'r1', status: QueueItemStatus.failed);
      when(() => mockQueueDataSource.getQueueItemById('q1'))
          .thenAnswer((_) async => item);
      when(() => mockQueueDataSource.updateStatus(any(), any()))
          .thenAnswer((_) async {});
      when(() => mockQueueDataSource.getAllItems()).thenAnswer((_) async => []);

      // Act
      final result = await repository.retry('q1');

      // Assert
      expect(result.isSuccess, isTrue);

      verify(() => mockQueueDataSource.updateStatus(
            'q1',
            QueueItemStatus.pending,
          )).called(1);

      verify(() => mockBackgroundSyncService.scheduleImmediateSync()).called(1);
    });

    test('retry falla si item no existe', () async {
      // Arrange — default setUp already stubs getQueueItemById → null

      // Act
      final result = await repository.retry('nonexistent');

      // Assert
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NotFoundFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // CANCEL
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Cancel', () {
    test('cancel elimina item de la cola', () async {
      // Arrange
      when(() => mockQueueDataSource.deleteQueueItem('q1'))
          .thenAnswer((_) async {});
      when(() => mockQueueDataSource.getAllItems()).thenAnswer((_) async => []);

      // Act
      final result = await repository.cancel('q1');

      // Assert
      expect(result.isSuccess, isTrue);
      verify(() => mockQueueDataSource.deleteQueueItem('q1')).called(1);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // CLEAR COMPLETED
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Clear Completed', () {
    test('clearCompleted elimina items completados y retorna count', () async {
      // Arrange
      when(() => mockQueueDataSource.deleteCompleted())
          .thenAnswer((_) async => 5);
      when(() => mockQueueDataSource.getAllItems()).thenAnswer((_) async => []);

      // Act
      final result = await repository.clearCompleted();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, 5);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // STREAMS
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Streams', () {
    test('watchQueue emite cambios después de enqueue', () async {
      // Arrange
      final draft = createMockDraft('r1');

      when(() => mockQueueDataSource.getQueueItemByReporte('r1'))
          .thenThrow(Exception('Not found'));
      when(() => mockDraftsBox.get('r1')).thenReturn(draft);
      when(() => mockReportQueueBox.put(any(), any()))
          .thenAnswer((_) async {});

      final modularItem = ReportQueueItem.fromDraft(
        reporteLocalId: 'r1',
        piscinaId: 'piscina_1',
        cuentaId: 'cuenta_1',
        fechaVisita: DateTime.now(),
        payload: '{"localId":"r1"}',
        imagePaths: [],
      );

      // First call to .values (duplicate check) returns empty,
      // second call (_notifyQueueChanged) returns the enqueued item.
      var callCount = 0;
      when(() => mockReportQueueBox.values).thenAnswer((_) {
        callCount++;
        if (callCount <= 1) return [];
        return [modularItem];
      });
      when(() => mockQueueDataSource.getAllItems())
          .thenAnswer((_) async => []);

      // Subscribe to the broadcast stream BEFORE enqueue
      final firstEmission = repository.watchQueue().first;

      // Act — enqueue triggers _notifyQueueChanged which adds to the stream
      await repository.enqueue('r1');

      // Wait for the stream emission
      final items = await firstEmission;

      // Assert
      expect(items, hasLength(1));
      expect(items.first.reporteId, 'r1');
    });
  });
}
