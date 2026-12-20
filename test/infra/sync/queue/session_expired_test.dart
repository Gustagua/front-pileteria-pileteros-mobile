// test/infra/sync/queue/session_expired_test.dart
//
// SYNC-07 (D-11): si el token de acceso vence a mitad de la corrida (el
// servidor responde 401), la cola no renueva la sesión: el ítem vuelve a
// `pending` sin gastar un intento y la corrida corta. Antes llamaba a
// `refreshSession` desde el worker y rotaba el token de la app.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/hive_config.dart';
import 'package:gpg/infra/sync/queue/models/add_product_queue_item.dart';
import 'package:gpg/infra/sync/queue/process_result.dart';
import 'package:gpg/infra/sync/queue/processors/add_product_processor.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockSchema extends Mock implements SupabaseQuerySchema {}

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

AddProductQueueItem _item(String id, {int attemptCount = 0}) =>
    AddProductQueueItem(
      clientLocalId: id,
      reporteId: 10,
      itemId: 3,
      cantidadUsada: 2,
      nombreSnapshot: 'Cloro',
      marcaSnapshot: 'Acme',
      addedAt: DateTime(2026, 12, 20),
      pileteroId: 'p-1',
      attemptCount: attemptCount,
    );

void main() {
  late Directory tmp;
  late MockSupabaseClient supabase;
  late MockSchema schema;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('session_expired_test_');
    Hive.init('${tmp.path}/hive');
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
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

  Future<AddProductProcessor> processorWith(
    List<AddProductQueueItem> items,
  ) async {
    final box = await Hive.openBox<AddProductQueueItem>(
      HiveBoxes.addProductQueue,
    );
    await box.clear();
    for (final item in items) {
      await box.put(item.clientLocalId, item);
    }
    await box.close();
    final processor = AddProductProcessor(
      supabase: supabase,
      logger: const NullLogger(),
    );
    addTearDown(processor.dispose);
    await processor.initialize();
    return processor;
  }

  test('un 401 deja el ítem en pending, sin gastar un intento', () async {
    when(() => schema.rpc(any(), params: any(named: 'params'))).thenAnswer(
      (_) => FakeRpc(
        error: const PostgrestException(
          message: 'JWT expired',
          code: 'PGRST301',
        ),
      ),
    );
    final processor = await processorWith([_item('a', attemptCount: 2)]);

    final result = await processor.processNext();

    expect(result, isA<ProcessRetry>());
    final item = processor.box!.get('a')!;
    expect(item.status, QueueStatus.pending);
    expect(item.attemptCount, 2);
    expect(item.lastError, contains('Sesión vencida'));
  });

  test(
    'un token vencido (AuthException) tampoco renueva: pending y listo',
    () async {
      when(
        () => schema.rpc(any(), params: any(named: 'params')),
      ).thenAnswer((_) => FakeRpc(error: const AuthException('JWT expired')));
      final processor = await processorWith([_item('a')]);

      await processor.processNext();

      final item = processor.box!.get('a')!;
      expect(item.status, QueueStatus.pending);
      expect(item.attemptCount, 0);
    },
  );

  test(
    'processAll corta en el primer 401: no recorre el resto ni se cuelga',
    () async {
      var calls = 0;
      when(() => schema.rpc(any(), params: any(named: 'params'))).thenAnswer((
        _,
      ) {
        calls++;
        return FakeRpc(
          error: const PostgrestException(
            message: 'JWT expired',
            code: 'PGRST301',
          ),
        );
      });
      final processor = await processorWith([
        _item('a'),
        _item('b'),
        _item('c'),
      ]);

      final summary = await processor.processAll().timeout(
        const Duration(seconds: 5),
      );

      expect(calls, 1);
      expect(summary.successCount, 0);
      for (final id in ['a', 'b', 'c']) {
        expect(processor.box!.get(id)!.status, QueueStatus.pending);
      }
    },
  );

  test(
    'una corrida nueva (token renovado) sube lo que quedó pendiente',
    () async {
      var expired = true;
      when(() => schema.rpc(any(), params: any(named: 'params'))).thenAnswer(
        (_) => expired
            ? FakeRpc(
                error: const PostgrestException(
                  message: 'JWT expired',
                  code: 'PGRST301',
                ),
              )
            : FakeRpc(value: {'success': true}),
      );
      final processor = await processorWith([_item('a'), _item('b')]);

      await processor.processAll();
      expired = false;
      final summary = await processor.processAll();

      expect(summary.successCount, 2);
      expect(processor.box!.isEmpty, isTrue);
    },
  );
}
