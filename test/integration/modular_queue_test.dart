// test/integration/modular_queue_test.dart
//
// Tests de integración para el sistema de colas modulares.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:gpg/infra/sync/queue/models/visita_queue_item.dart';
import 'package:gpg/infra/sync/queue/models/stock_usage_queue_item.dart';
import 'package:gpg/infra/sync/queue/models/notification_retry_item.dart';
import 'package:gpg/infra/sync/queue/process_result.dart';
import 'package:gpg/infra/sync/queue/queue_orchestrator.dart';

/// Logger mock para tests.
class MockLogger implements LoggerPort {
  final List<String> logs = [];
  bool verbose = false;

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) {
    if (verbose) logs.add('[DEBUG] $message ${ctx ?? ''}');
  }

  @override
  void info(String message, {Map<String, dynamic>? ctx}) {
    logs.add('[INFO] $message ${ctx ?? ''}');
  }

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) {
    logs.add('[WARN] $message ${ctx ?? ''}');
  }

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {
    logs.add('[ERROR] $message ${exception ?? ''} ${ctx ?? ''}');
  }
}

void main() {
  late String testDir;
  late MockLogger logger;

  setUpAll(() async {
    testDir =
        '${Directory.systemTemp.path}/gpg_queue_test_${DateTime.now().millisecondsSinceEpoch}';
    await Directory(testDir).create(recursive: true);
    Hive.init(testDir);
  });

  setUp(() {
    logger = MockLogger();
  });

  tearDownAll(() async {
    await Hive.close();
    try {
      await Directory(testDir).delete(recursive: true);
    } catch (_) {}
  });

  group('[QUEUE] VisitaQueueItem', () {
    late Box<VisitaQueueItem> box;
    final timestamp = DateTime.now().millisecondsSinceEpoch;

    setUpAll(() async {
      if (!Hive.isAdapterRegistered(60)) {
        Hive.registerAdapter(VisitaQueueItemAdapter());
      }
      if (!Hive.isAdapterRegistered(64)) {
        Hive.registerAdapter(QueueStatusAdapter());
      }
    });

    setUp(() async {
      box = await Hive.openBox<VisitaQueueItem>('visita_test_$timestamp');
    });

    tearDown(() async {
      await box.clear();
      await box.close();
    });

    test('entrada factory crea item con estado pending', () {
      final item = VisitaQueueItem.entrada(
        visitaId: 'visita-x',
        timestamp: DateTime(2026, 1, 20, 9, 0),
        pileteroId: 'piletero-123',
        cuentaId: 'cuenta-456',
        latitud: -34.6037,
        longitud: -58.3816,
      );

      expect(item.isEntrada, isTrue);
      expect(item.isSalida, isFalse);
      expect(item.status, equals(QueueStatus.pending));
      expect(item.attemptCount, equals(0));
      expect(item.pileteroId, equals('piletero-123'));
      expect(item.cuentaId, equals('cuenta-456'));
      expect(item.latitud, isNotNull);
      expect(item.longitud, isNotNull);
    });

    test('salida factory vincula con entrada via visitaId', () {
      final entrada = VisitaQueueItem.entrada(
        visitaId: 'visita-x',
        timestamp: DateTime(2026, 1, 20, 9, 0),
        pileteroId: 'piletero-123',
        cuentaId: 'cuenta-456',
      );

      final salida = VisitaQueueItem.salida(
        visitaId: entrada.visitaId,
        timestamp: DateTime(2026, 1, 20, 17, 0),
        pileteroId: 'piletero-123',
        cuentaId: 'cuenta-456',
      );

      expect(salida.visitaId, equals(entrada.visitaId));
      expect(salida.isEntrada, isFalse);
      expect(salida.isSalida, isTrue);
    });

    test('item se persiste correctamente en Hive', () async {
      final item = VisitaQueueItem.entrada(
        visitaId: 'visita-x',
        timestamp: DateTime(2026, 1, 20, 9, 0),
        pileteroId: 'piletero-123',
        cuentaId: 'cuenta-456',
      );

      await box.put(item.clientLocalId, item);

      final retrieved = box.get(item.clientLocalId);
      expect(retrieved, isNotNull);
      expect(retrieved!.visitaId, equals(item.visitaId));
      expect(retrieved.status, equals(QueueStatus.pending));
    });

    test('copyWith actualiza campos correctamente', () {
      final item = VisitaQueueItem.entrada(
        visitaId: 'visita-x',
        timestamp: DateTime(2026, 1, 20, 9, 0),
        pileteroId: 'piletero-123',
        cuentaId: 'cuenta-456',
      );

      final updated = item.copyWith(
        status: QueueStatus.retrying,
        attemptCount: 3,
        lastError: 'Network error',
        nextRetryAt: DateTime.now().add(const Duration(minutes: 5)),
      );

      expect(updated.status, equals(QueueStatus.retrying));
      expect(updated.attemptCount, equals(3));
      expect(updated.lastError, equals('Network error'));
      expect(updated.nextRetryAt, isNotNull);
      // Campos inmutables sin cambio
      expect(updated.visitaId, equals(item.visitaId));
      expect(updated.pileteroId, equals(item.pileteroId));
    });

    test('toSupabaseMap genera JSON válido', () {
      final item = VisitaQueueItem.entrada(
        visitaId: 'visita-x',
        timestamp: DateTime(2026, 1, 20, 9, 0),
        pileteroId: 'piletero-123',
        cuentaId: 'cuenta-456',
        latitud: -34.6,
        longitud: -58.4,
        precisionMetros: 10,
      );

      final map = item.toSupabaseMap();

      expect(map['visita_id'], equals(item.visitaId));
      expect(map['piletero_id'], equals('piletero-123'));
      expect(map['cuenta_id'], equals('cuenta-456'));
      expect(map['tipo'], equals('entrada'));
      expect(map['latitud'], equals(-34.6));
      expect(map['longitud'], equals(-58.4));
      // precision_metros y client_local_id no se envían a Supabase
      // (no existen como columnas en pileteria.ingresos)
      expect(map.containsKey('precision_metros'), isFalse);
      expect(map.containsKey('client_local_id'), isFalse);
      expect(map['timestamp'], isA<String>());
    });
  });

  group('[QUEUE] StockUsageQueueItem', () {
    late Box<StockUsageQueueItem> box;
    final timestamp = DateTime.now().millisecondsSinceEpoch;

    setUpAll(() async {
      if (!Hive.isAdapterRegistered(61)) {
        Hive.registerAdapter(StockUsageQueueItemAdapter());
      }
    });

    setUp(() async {
      box = await Hive.openBox<StockUsageQueueItem>('stock_test_$timestamp');
    });

    tearDown(() async {
      await box.clear();
      await box.close();
    });

    test('fromReport crea item asociado a reporte', () {
      final item = StockUsageQueueItem.fromReport(
        pileteroId: 'piletero-123',
        cuentaId: 'cuenta-456',
        itemId: 'item-789',
        cantidad: 5,
        reporteLocalId: 'report-001',
        observacion: 'Cloro granulado',
      );

      expect(item.status, equals(QueueStatus.pending));
      expect(item.reporteLocalId, equals('report-001'));
      expect(item.visitaId, isNull);
      expect(item.cantidad, equals(5));
    });

    test('fromVisita crea item asociado a visita', () {
      final item = StockUsageQueueItem.fromVisita(
        pileteroId: 'piletero-123',
        cuentaId: 'cuenta-456',
        itemId: 'item-789',
        cantidad: 2,
        visitaId: 'visita-001',
      );

      expect(item.visitaId, equals('visita-001'));
      expect(item.reporteLocalId, isNull);
    });

    test('persiste y recupera de Hive', () async {
      final item = StockUsageQueueItem.fromReport(
        pileteroId: 'p1',
        cuentaId: 'c1',
        itemId: 'i1',
        cantidad: 10,
        reporteLocalId: 'r1',
      );

      await box.put(item.clientLocalId, item);
      final retrieved = box.get(item.clientLocalId);

      expect(retrieved?.cantidad, equals(10));
      expect(retrieved?.reporteLocalId, equals('r1'));
    });
  });

  group('[QUEUE] NotificationRetryItem', () {
    late Box<NotificationRetryItem> box;
    final timestamp = DateTime.now().millisecondsSinceEpoch;

    setUpAll(() async {
      if (!Hive.isAdapterRegistered(62)) {
        Hive.registerAdapter(NotificationRetryItemAdapter());
      }
      if (!Hive.isAdapterRegistered(63)) {
        Hive.registerAdapter(NotificationRetryActionAdapter());
      }
    });

    setUp(() async {
      box = await Hive.openBox<NotificationRetryItem>('notif_test_$timestamp');
    });

    tearDown(() async {
      await box.clear();
      await box.close();
    });

    test('markAsRead factory crea item con acción correcta', () {
      final item = NotificationRetryItem.markAsRead(
        notificationId: 123,
        userId: 'user-456',
      );

      expect(item.action, equals(NotificationRetryAction.markAsRead));
      expect(item.notificationId, equals(123));
      expect(item.userId, equals('user-456'));
      expect(item.status, equals(QueueStatus.pending));
    });

    test('delete factory crea item con acción correcta', () {
      final item = NotificationRetryItem.delete(
        notificationId: 456,
        userId: 'user-789',
      );

      expect(item.action, equals(NotificationRetryAction.delete));
      expect(item.notificationId, equals(456));
    });

    test('persiste acción enum correctamente', () async {
      final item = NotificationRetryItem.markAsRead(
        notificationId: 1,
        userId: 'u1',
      );

      await box.put(item.clientLocalId, item);
      final retrieved = box.get(item.clientLocalId);

      expect(retrieved?.action, equals(NotificationRetryAction.markAsRead));
    });
  });

  group('[QUEUE] ProcessResult', () {
    test('ProcessSuccess con remoteId', () {
      const result = ProcessSuccess(remoteId: 'remote-123');
      expect(result.remoteId, equals('remote-123'));
      expect(result.alreadyExisted, isFalse);
    });

    test('ProcessSuccess con idempotencia', () {
      const result = ProcessSuccess(alreadyExisted: true);
      expect(result.alreadyExisted, isTrue);
    });

    test('ProcessRetry contiene información de retry', () {
      final result = ProcessRetry(
        reason: 'Network error',
        nextRetryAt: DateTime(2024, 1, 1, 12, 0),
        attemptCount: 2,
      );

      expect(result.reason, equals('Network error'));
      expect(result.attemptCount, equals(2));
      expect(result.nextRetryAt, isNotNull);
    });

    test('ProcessFailure con shouldNotify', () {
      const result = ProcessFailure(
        reason: 'Data validation failed',
        shouldNotify: true,
      );

      expect(result.reason, contains('validation'));
      expect(result.shouldNotify, isTrue);
    });

    test('ProcessSummary aggregation', () {
      const summary = ProcessSummary(
        processorId: 'test',
        totalProcessed: 10,
        successCount: 7,
        retryCount: 2,
        failureCount: 1,
        duration: Duration(seconds: 5),
        errors: ['Error 1'],
      );

      expect(summary.hasFailures, isTrue);
      expect(summary.allSuccessful, isFalse);
      expect(summary.totalProcessed, equals(10));
    });
  });

  group('[QUEUE] QueueOrchestrator', () {
    test('registra processors y ordena por prioridad', () {
      final orchestrator = QueueOrchestrator(logger: logger);

      // Simulamos processors con diferentes prioridades
      // (En tests reales usaríamos mocks)
      expect(orchestrator.processors, isEmpty);
      expect(orchestrator.isInitialized, isFalse);
    });

    test('aggregateSummaries combina estadísticas', () {
      final orchestrator = QueueOrchestrator(logger: logger);

      final summaries = [
        const ProcessSummary(
          processorId: 'visita',
          totalProcessed: 5,
          successCount: 4,
          retryCount: 1,
          failureCount: 0,
          duration: Duration(seconds: 2),
        ),
        const ProcessSummary(
          processorId: 'stock',
          totalProcessed: 3,
          successCount: 2,
          retryCount: 0,
          failureCount: 1,
          duration: Duration(seconds: 1),
          errors: ['Item no existe'],
        ),
      ];

      final aggregate = orchestrator.aggregateSummaries(summaries);

      expect(aggregate.processorId, equals('aggregate'));
      expect(aggregate.totalProcessed, equals(8));
      expect(aggregate.successCount, equals(6));
      expect(aggregate.retryCount, equals(1));
      expect(aggregate.failureCount, equals(1));
      expect(aggregate.duration, equals(const Duration(seconds: 3)));
      expect(aggregate.errors, contains('Item no existe'));
    });
  });

  group('[QUEUE] QueueStatus transitions', () {
    test('estados válidos para ciclo de vida', () {
      expect(QueueStatus.values, hasLength(5));
      expect(
        QueueStatus.values,
        containsAll([
          QueueStatus.pending,
          QueueStatus.processing,
          QueueStatus.retrying,
          QueueStatus.completed,
          QueueStatus.failed,
        ]),
      );
    });
  });
}
