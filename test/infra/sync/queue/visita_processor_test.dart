// test/infra/sync/queue/visita_processor_test.dart
//
// T-15 (SYNC-04): la salida de una visita no se envía mientras su entrada siga
// en la cola, aunque el reloj del teléfono retroceda entre una y otra.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/queue/models/visita_queue_item.dart';
import 'package:gpg/infra/sync/queue/process_result.dart';
import 'package:gpg/infra/sync/queue/processors/visita_processor.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockSchema extends Mock implements SupabaseQuerySchema {}

class MockQueryBuilder extends Mock implements SupabaseQueryBuilder {}

class MockLoggerPort extends Mock implements LoggerPort {}

/// Respuesta de `insert(...)`: un thenable que resuelve a [value].
class FakeInsert extends Fake implements PostgrestFilterBuilder<dynamic> {
  FakeInsert(this.value);
  final dynamic value;

  @override
  Future<R> then<R>(
    FutureOr<R> Function(dynamic value) onValue, {
    Function? onError,
  }) => Future<dynamic>.value(value).then(onValue, onError: onError);
}

void main() {
  late Directory tmp;
  late MockSupabaseClient supabase;
  late MockSchema schema;
  late MockQueryBuilder ingresos;
  late MockLoggerPort logger;
  late VisitaProcessor processor;
  late Box<VisitaQueueItem> box;
  late List<Map<String, dynamic>> enviados;

  setUpAll(() async {
    registerFallbackValue(<String, dynamic>{});
    tmp = await Directory.systemTemp.createTemp('visita_processor_test_');
    Hive.init('${tmp.path}/hive');
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(60)) {
      Hive.registerAdapter(VisitaQueueItemAdapter());
    }
  });

  tearDownAll(() async {
    await Hive.close();
    await tmp.delete(recursive: true);
  });

  setUp(() async {
    enviados = [];
    supabase = MockSupabaseClient();
    schema = MockSchema();
    ingresos = MockQueryBuilder();
    logger = MockLoggerPort();
    when(() => logger.debug(any(), ctx: any(named: 'ctx'))).thenReturn(null);
    when(() => logger.info(any(), ctx: any(named: 'ctx'))).thenReturn(null);
    when(() => logger.warn(any(), ctx: any(named: 'ctx'))).thenReturn(null);
    when(() => supabase.schema(any())).thenReturn(schema);
    when(() => schema.from('ingresos')).thenAnswer((_) => ingresos);
    when(() => ingresos.insert(any())).thenAnswer((inv) {
      enviados.add(
        Map<String, dynamic>.from(inv.positionalArguments.first as Map),
      );
      return FakeInsert(null);
    });

    processor = VisitaProcessor(supabase: supabase, logger: logger);
    await processor.initialize();
    box = processor.box!;
    await box.clear();
  });

  tearDown(() async {
    await processor.dispose();
  });

  VisitaQueueItem entrada(String visitaId, DateTime hora) =>
      VisitaQueueItem.entrada(
        visitaId: visitaId,
        pileteroId: 'p-1',
        cuentaId: 'c-1',
        timestamp: hora,
      );

  VisitaQueueItem salida(String visitaId, DateTime hora) =>
      VisitaQueueItem.salida(
        visitaId: visitaId,
        pileteroId: 'p-1',
        cuentaId: 'c-1',
        timestamp: hora,
      );

  Future<void> encolar(VisitaQueueItem item) =>
      box.put(item.clientLocalId, item);

  group('[PROCESSOR] VisitaProcessor - la salida espera a su entrada (T-15)', () {
    test('con la entrada pendiente, la salida no se envía', () async {
      final e = entrada('v-1', DateTime(2026, 1, 20, 9, 0));
      final s = salida('v-1', DateTime(2026, 1, 20, 10, 0));
      await encolar(e);
      await encolar(s);

      final pendientes = processor.getPendingItems(box);

      expect(pendientes.map((i) => i.clientLocalId), [e.clientLocalId]);
    });

    test(
      'con la entrada esperando un reintento, la salida sigue sin enviarse',
      () async {
        final e = entrada('v-1', DateTime(2026, 1, 20, 9, 0)).copyWith(
          status: QueueStatus.retrying,
          attemptCount: 1,
          nextRetryAt: DateTime.now().add(const Duration(minutes: 10)),
        );
        final s = salida('v-1', DateTime(2026, 1, 20, 10, 0));
        await encolar(e);
        await encolar(s);

        expect(processor.getPendingItems(box), isEmpty);
        expect(await processor.hasPending(), isFalse);
        expect(await processor.processNext(), isA<ProcessEmpty>());
        expect(enviados, isEmpty);
      },
    );

    test(
      'la entrada en processing (en vuelo) también retiene a la salida',
      () async {
        final e = entrada('v-1', DateTime(2026, 1, 20, 9, 0)).copyWith(
          status: QueueStatus.processing,
          processingStartedAt: DateTime.now(),
        );
        await encolar(e);
        await encolar(salida('v-1', DateTime(2026, 1, 20, 10, 0)));

        expect(processor.getPendingItems(box), isEmpty);
      },
    );

    test(
      'aunque el reloj retroceda y la salida parezca anterior, espera',
      () async {
        // La salida se creó "antes" que la entrada según el reloj del teléfono.
        final e = entrada('v-1', DateTime(2026, 1, 20, 9, 0));
        final s = salida('v-1', DateTime(2026, 1, 20, 8, 0));
        await encolar(s);
        await encolar(e);

        expect(processor.getPendingItems(box).map((i) => i.clientLocalId), [
          e.clientLocalId,
        ]);
      },
    );

    test('al salir la entrada, la salida se envía con el mismo visita_id y '
        'la hora de la pantalla', () async {
      final horaEntrada = DateTime(2026, 1, 20, 9, 0);
      final horaSalida = DateTime(2026, 1, 20, 9, 45);
      await encolar(entrada('v-1', horaEntrada));
      await encolar(salida('v-1', horaSalida));

      final resumen = await processor.processAll();

      expect(resumen.successCount, 2);
      expect(enviados, hasLength(2));
      expect(enviados[0]['tipo'], 'entrada');
      expect(enviados[1]['tipo'], 'salida');
      expect(enviados[0]['visita_id'], 'v-1');
      expect(enviados[1]['visita_id'], 'v-1');
      expect(enviados[0]['timestamp'], horaEntrada.toIso8601String());
      expect(enviados[1]['timestamp'], horaSalida.toIso8601String());
      expect(box.isEmpty, isTrue);
    });

    test(
      'una salida cuya entrada ya llegó al servidor se envía sin esperar',
      () async {
        final s = salida('v-1', DateTime(2026, 1, 20, 10, 0));
        await encolar(s);

        expect(processor.getPendingItems(box).map((i) => i.clientLocalId), [
          s.clientLocalId,
        ]);
      },
    );

    test(
      'la espera es por visita: otra entrada no retiene la salida ajena',
      () async {
        final e2 = entrada('v-2', DateTime(2026, 1, 20, 9, 0));
        final s1 = salida('v-1', DateTime(2026, 1, 20, 10, 0));
        await encolar(e2);
        await encolar(s1);

        expect(
          processor.getPendingItems(box).map((i) => i.clientLocalId).toSet(),
          {e2.clientLocalId, s1.clientLocalId},
        );
      },
    );
  });
}
