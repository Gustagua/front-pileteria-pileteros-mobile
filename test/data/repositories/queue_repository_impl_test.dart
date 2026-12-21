// test/data/repositories/queue_repository_impl_test.dart
//
// Tests para QueueRepositoryImpl.
//
// v2.0: El repositorio SOLO maneja encolar/consultar/gestionar.
// El procesamiento real lo hace BackgroundSyncService (WorkManager).
// El procesamiento no se prueba acá: el repositorio solo pide el disparo.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/repositories/queue_repository_impl.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/immediate_sync_scheduler.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart' as modular;
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';

// ════════════════════════════════════════════════════════════════════════════
// MOCKS
// ════════════════════════════════════════════════════════════════════════════

class MockDraftsBox extends Mock implements Box<ReportDraftModel> {}

class MockReportQueueBox extends Mock implements Box<ReportQueueItem> {}

class MockBackgroundSyncService extends Mock implements ImmediateSyncScheduler {}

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

  late MockDraftsBox mockDraftsBox;
  late MockReportQueueBox mockReportQueueBox;
  late MockBackgroundSyncService mockBackgroundSyncService;
  late TestLogger testLogger;
  late QueueRepositoryImpl repository;

  setUp(() {
    mockDraftsBox = MockDraftsBox();
    mockReportQueueBox = MockReportQueueBox();
    mockBackgroundSyncService = MockBackgroundSyncService();
    testLogger = TestLogger();

    repository = QueueRepositoryImpl(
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
        ReportQueueItem.fromDraft(
          reporteLocalId: 'r1',
          piscinaId: 'p1',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          payload: '{}',
          imagePaths: const [],
        ),
        ReportQueueItem.fromDraft(
          reporteLocalId: 'r2',
          piscinaId: 'p1',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          payload: '{}',
          imagePaths: const [],
        ).copyWith(status: modular.QueueStatus.completed),
      ];
      when(() => mockReportQueueBox.values).thenReturn(items);

      // Act
      final result = await repository.getQueueItems();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, hasLength(2));
    });

    test('getPendingItems retorna solo items pending', () async {
      // Arrange
      final pendingItems = [
        ReportQueueItem.fromDraft(
          reporteLocalId: 'r1',
          piscinaId: 'p1',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          payload: '{}',
          imagePaths: const [],
        ),
      ];
      when(() => mockReportQueueBox.values).thenReturn(pendingItems);

      // Act
      final result = await repository.getPendingItems();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, hasLength(1));
      expect(result.value.first.status, QueueItemStatus.pending);
    });

    test('getQueueItemByReporte retorna item por reporteId', () async {
      // Arrange
      final item = ReportQueueItem.fromDraft(
        reporteLocalId: 'r1',
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: DateTime.now(),
        payload: '{}',
        imagePaths: const [],
      );
      when(() => mockReportQueueBox.values).thenReturn([item]);

      // Act
      final result = await repository.getQueueItemByReporte('r1');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value?.reporteId, 'r1');
    });

    test('getQueueItemByReporte retorna null si no existe', () async {
      // Arrange
      when(() => mockReportQueueBox.values).thenReturn([]);

      // Act
      final result = await repository.getQueueItemByReporte('nonexistent');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isNull);
    });

    test('getQueueStats retorna conteo por status', () async {
      // Arrange
      final statsItems = [
        ReportQueueItem.fromDraft(
          reporteLocalId: 'r1',
          piscinaId: 'p1',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          payload: '{}',
          imagePaths: const [],
        ),
        ReportQueueItem.fromDraft(
          reporteLocalId: 'r2',
          piscinaId: 'p1',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          payload: '{}',
          imagePaths: const [],
        ).copyWith(status: modular.QueueStatus.completed),
        ReportQueueItem.fromDraft(
          reporteLocalId: 'r3',
          piscinaId: 'p1',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          payload: '{}',
          imagePaths: const [],
        ).copyWith(status: modular.QueueStatus.failed),
      ];
      when(() => mockReportQueueBox.values).thenReturn(statsItems);

      // Act
      final result = await repository.getQueueStats();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value[QueueItemStatus.pending], 1);
      expect(result.value[QueueItemStatus.completed], 1);
      expect(result.value[QueueItemStatus.failed], 1);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // ENQUEUE
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Enqueue', () {
    test('enqueue crea nuevo item cuando no existe', () async {
      // Arrange
      final draft = createMockDraft('report_new');
      when(() => mockDraftsBox.get('report_new')).thenReturn(draft);
      when(() => mockReportQueueBox.put(any(), any()))
          .thenAnswer((_) async {});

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

    test('enqueue falla si draft no existe', () async {
      // Arrange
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

      when(() => mockDraftsBox.get('r1')).thenReturn(draft);

      ReportQueueItem? savedItem;
      when(() => mockReportQueueBox.put(any(), any()))
          .thenAnswer((invocation) async {
        savedItem = invocation.positionalArguments[1] as ReportQueueItem;
      });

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
      final item = ReportQueueItem.fromDraft(
        reporteLocalId: 'r1',
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: DateTime.now(),
        payload: '{}',
        imagePaths: const [],
      ).copyWith(status: modular.QueueStatus.failed);
      when(() => mockReportQueueBox.get('q1')).thenReturn(item);
      when(() => mockReportQueueBox.put(any(), any())).thenAnswer((_) async {});

      // Act
      final result = await repository.retry('q1');

      // Assert
      expect(result.isSuccess, isTrue);

      verify(() => mockReportQueueBox.put('q1', any())).called(1);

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
      when(() => mockReportQueueBox.containsKey('q1')).thenReturn(true);
      when(() => mockReportQueueBox.delete('q1')).thenAnswer((_) async {});

      // Act
      final result = await repository.cancel('q1');

      // Assert
      expect(result.isSuccess, isTrue);
      verify(() => mockReportQueueBox.delete('q1')).called(1);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // CLEAR COMPLETED
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Clear Completed', () {
    test('clearCompleted elimina items completados y retorna count', () async {
      // Arrange
      when(() => mockReportQueueBox.keys).thenReturn(['a', 'b']);
      when(() => mockReportQueueBox.get('a')).thenReturn(
        ReportQueueItem.fromDraft(
          reporteLocalId: 'r1',
          piscinaId: 'p1',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          payload: '{}',
          imagePaths: const [],
        ).copyWith(status: modular.QueueStatus.completed),
      );
      when(() => mockReportQueueBox.get('b')).thenReturn(
        ReportQueueItem.fromDraft(
          reporteLocalId: 'r2',
          piscinaId: 'p1',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          payload: '{}',
          imagePaths: const [],
        ).copyWith(status: modular.QueueStatus.pending),
      );
      when(() => mockReportQueueBox.delete('a')).thenAnswer((_) async {});

      // Act
      final result = await repository.clearCompleted();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, 1);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // STREAMS
  // ══════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Streams', () {
    test('watchQueue emite cambios después de enqueue', () async {
      // Arrange
      final draft = createMockDraft('r1');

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
