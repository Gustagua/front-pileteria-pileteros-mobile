// test/infra/sync/queue/stuck_processing_test.dart
//
// T-01 y T-19 (parte del teléfono) de SYNC-02: un trabajo que quedó en
// `processing` porque el proceso murió vuelve a `pending` al iniciar el
// procesador; y un error de red al agregar un producto lo deja en `retrying`,
// no en `processing`.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/repositories/image_upload_repository.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/hive_config.dart';
import 'package:gpg/infra/sync/queue/base_queue_processor.dart';
import 'package:gpg/infra/sync/queue/models/add_product_queue_item.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/process_result.dart';
import 'package:gpg/infra/sync/queue/processors/add_product_processor.dart';
import 'package:gpg/infra/sync/queue/processors/report_processor.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockSchema extends Mock implements SupabaseQuerySchema {}

class MockImageUploadRepository extends Mock implements ImageUploadRepository {}

/// Respuesta de `rpc(...)`: un thenable que resuelve a [value] o falla con
/// [error].
class FakeRpc extends Fake implements PostgrestFilterBuilder<dynamic> {
  FakeRpc({this.value, this.error});
  final dynamic value;
  final Object? error;

  @override
  Future<R> then<R>(
    FutureOr<R> Function(dynamic value) onValue, {
    Function? onError,
  }) {
    final future = error != null
        ? Future<dynamic>.error(error!)
        : Future<dynamic>.value(value);
    return future.then(onValue, onError: onError);
  }
}

const _threshold = BaseQueueProcessor.stuckProcessingThreshold;

void main() {
  late Directory tmp;
  late MockSupabaseClient supabase;
  late MockSchema schema;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('stuck_processing_test_');
    Hive.init('${tmp.path}/hive');
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(70)) {
      Hive.registerAdapter(ReportQueueItemAdapter());
    }
    if (!Hive.isAdapterRegistered(69)) {
      Hive.registerAdapter(AddProductQueueItemAdapter());
    }
  });

  tearDownAll(() async {
    await Hive.close();
    await tmp.delete(recursive: true);
  });

  setUp(() {
    supabase = MockSupabaseClient();
    schema = MockSchema();
    when(() => supabase.schema(any())).thenReturn(schema);
  });

  ReportProcessor newReportProcessor() => ReportProcessor(
        supabase: supabase,
        imageUploadRepository: MockImageUploadRepository(),
        logger: const NullLogger(),
      );

  AddProductProcessor newAddProductProcessor() =>
      AddProductProcessor(supabase: supabase, logger: const NullLogger());

  ReportQueueItem reportItem({
    required QueueStatus status,
    DateTime? processingStartedAt,
    int attemptCount = 0,
    String id = 'rep-1',
  }) =>
      ReportQueueItem(
        clientLocalId: id,
        reporteLocalId: 'local-$id',
        piscinaId: '1',
        cuentaId: '1',
        fechaVisita: DateTime(2026, 12, 18),
        payload: '{}',
        imagePaths: const [],
        status: status,
        attemptCount: attemptCount,
        processingStartedAt: processingStartedAt,
      );

  AddProductQueueItem productItem({
    required QueueStatus status,
    DateTime? processingStartedAt,
    String id = 'prod-1',
  }) =>
      AddProductQueueItem(
        clientLocalId: id,
        reporteId: 10,
        itemId: 3,
        cantidadUsada: 2,
        nombreSnapshot: 'Cloro',
        marcaSnapshot: 'Acme',
        addedAt: DateTime(2026, 12, 18),
        pileteroId: 'p-1',
        status: status,
        processingStartedAt: processingStartedAt,
      );

  /// Deja [items] guardados en la box y reinicia el procesador, como cuando
  /// la app o el worker arrancan después de que el proceso murió.
  Future<Box<ReportQueueItem>> reiniciarReportes(
    List<ReportQueueItem> items,
  ) async {
    final box = await Hive.openBox<ReportQueueItem>(HiveBoxes.reportQueue);
    await box.clear();
    for (final item in items) {
      await box.put(item.clientLocalId, item);
    }
    await box.close();
    final processor = newReportProcessor();
    addTearDown(processor.dispose);
    await processor.initialize();
    return processor.box!;
  }

  Future<Box<AddProductQueueItem>> reiniciarProductos(
    List<AddProductQueueItem> items,
  ) async {
    final box =
        await Hive.openBox<AddProductQueueItem>(HiveBoxes.addProductQueue);
    await box.clear();
    for (final item in items) {
      await box.put(item.clientLocalId, item);
    }
    await box.close();
    final processor = newAddProductProcessor();
    addTearDown(processor.dispose);
    await processor.initialize();
    return processor.box!;
  }

  group('T-01: reportes trabados en processing', () {
    test('más de 10 minutos en processing: vuelve a pending al iniciar',
        () async {
      final box = await reiniciarReportes([
        reportItem(
          status: QueueStatus.processing,
          processingStartedAt:
              DateTime.now().subtract(_threshold + const Duration(minutes: 1)),
          attemptCount: 2,
        ),
      ]);

      final item = box.get('rep-1')!;
      expect(item.status, QueueStatus.pending);
      expect(item.attemptCount, 2, reason: 'no cuenta como un intento nuevo');
    });

    test('el reporte rescatado vuelve a ser elegible para subir', () async {
      final box = await reiniciarReportes([
        reportItem(
          status: QueueStatus.processing,
          processingStartedAt:
              DateTime.now().subtract(const Duration(hours: 2)),
        ),
      ]);

      final processor = newReportProcessor();
      addTearDown(processor.dispose);
      expect(processor.getPendingItems(box).map((i) => i.clientLocalId),
          ['rep-1']);
    });

    test(
        'menos de 10 minutos en processing: se deja como está (otro '
        'proceso lo está subiendo)', () async {
      final box = await reiniciarReportes([
        reportItem(
          status: QueueStatus.processing,
          processingStartedAt:
              DateTime.now().subtract(const Duration(minutes: 2)),
        ),
      ]);

      expect(box.get('rep-1')!.status, QueueStatus.processing);
    });

    test(
        'processing sin marca de inicio (lo dejó una versión anterior): '
        'se rescata', () async {
      final box = await reiniciarReportes([
        reportItem(status: QueueStatus.processing),
      ]);

      expect(box.get('rep-1')!.status, QueueStatus.pending);
    });

    test('no toca los otros estados', () async {
      final box = await reiniciarReportes([
        reportItem(status: QueueStatus.pending, id: 'a'),
        reportItem(status: QueueStatus.retrying, id: 'b', attemptCount: 3),
        reportItem(status: QueueStatus.failed, id: 'c'),
        reportItem(
          status: QueueStatus.processing,
          id: 'd',
          processingStartedAt: DateTime.now().subtract(const Duration(days: 1)),
        ),
      ]);

      expect(box.get('a')!.status, QueueStatus.pending);
      expect(box.get('b')!.status, QueueStatus.retrying);
      expect(box.get('b')!.attemptCount, 3);
      expect(box.get('c')!.status, QueueStatus.failed);
      expect(box.get('d')!.status, QueueStatus.pending);
    });

    test('procesar un reporte deja la marca de inicio en processing', () async {
      final box = await reiniciarReportes([
        reportItem(status: QueueStatus.pending),
      ]);
      final processor = newReportProcessor();
      addTearDown(processor.dispose);
      await processor.initialize();

      final antes = DateTime.now();
      await processor.updateItemStatus(
        box.get('rep-1')!,
        QueueStatus.processing,
      );

      final item = box.get('rep-1')!;
      expect(item.status, QueueStatus.processing);
      expect(item.processingStartedAt, isNotNull);
      expect(
        item.processingStartedAt!
            .isBefore(antes.subtract(const Duration(seconds: 1))),
        isFalse,
      );
    });
  });

  group('T-19 (teléfono): productos agregados', () {
    test('AddProductQueueItem implementa QueueItemMixin', () {
      expect(productItem(status: QueueStatus.pending), isA<QueueItemMixin>());
    });

    test('más de 10 minutos en processing: vuelve a pending al iniciar',
        () async {
      final box = await reiniciarProductos([
        productItem(
          status: QueueStatus.processing,
          processingStartedAt:
              DateTime.now().subtract(_threshold + const Duration(minutes: 1)),
        ),
      ]);

      expect(box.get('prod-1')!.status, QueueStatus.pending);
    });

    test('un error de red lo deja en retrying, no en processing', () async {
      when(() => schema.rpc(any(), params: any(named: 'params')))
          .thenAnswer((_) => FakeRpc(error: const SocketException('sin red')));
      final box = await reiniciarProductos([
        productItem(status: QueueStatus.pending),
      ]);
      final processor = newAddProductProcessor();
      addTearDown(processor.dispose);
      await processor.initialize();

      final result = await processor.processNext();

      expect(result, isA<ProcessRetry>());
      final item = box.get('prod-1')!;
      expect(item.status, QueueStatus.retrying);
      expect(item.attemptCount, 1);
      expect(item.nextRetryAt, isNotNull);
    });

    test('el producto en retrying vuelve a procesarse y sale', () async {
      when(() => schema.rpc(any(), params: any(named: 'params')))
          .thenAnswer((_) => FakeRpc(value: {'success': true}));
      final box = await reiniciarProductos([
        productItem(status: QueueStatus.pending)
          ..status = QueueStatus.retrying
          ..nextRetryAt = DateTime.now().subtract(const Duration(seconds: 1)),
      ]);
      final processor = newAddProductProcessor();
      addTearDown(processor.dispose);
      await processor.initialize();

      final result = await processor.processNext();

      expect(result, isA<ProcessSuccess>());
      expect(box.get('prod-1'), isNull);
    });
  });
}
