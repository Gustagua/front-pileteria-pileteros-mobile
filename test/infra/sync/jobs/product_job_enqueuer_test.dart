// test/infra/sync/jobs/product_job_enqueuer_test.dart
//
// SYNC-25 (mobile#33): los productos agregados a un reporte se encolan en el
// motor nuevo y salen por su transporte. Cubre D-29 (nunca se abandonan por
// errores) y D-21 (un reintento no suma dos veces: viaja con la misma clave).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/repositories/report_repository.dart';
import 'package:gpg/infra/sync/adapters/supabase_job_transport.dart';
import 'package:gpg/infra/sync/jobs/product_job_enqueuer.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _user = 'piletero-1';

const _data = AddProductData(
  reporteId: 55,
  itemId: 3,
  cantidadUsada: 2.5,
  nombreSnapshot: 'Cloro',
  marcaSnapshot: 'Acme',
);

class _Calls {
  final List<({String function, Map<String, Object?> params})> list = [];
}

/// Un almacén cuyo disco falla al guardar. `InMemoryJobStore` es `final`: se
/// implementa la interfaz y no se usa nada más que `enqueue`.
final class _ThrowingStore implements JobStore {
  @override
  Future<SyncJob> enqueue(NewJob job) => throw StateError('disco lleno');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingLogger extends NullLogger {
  final List<String> errors = [];

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => errors.add('${ctx?['event']}');
}

void main() {
  late InMemoryJobStore store;
  late _RecordingLogger logger;
  var counter = 0;
  final now = DateTime(2026, 12, 21, 10, 30);

  ProductJobEnqueuer build({JobStore? Function()? jobStore}) =>
      ProductJobEnqueuer(
        jobStore: jobStore ?? () => store,
        newJobId: () => 'prod-${++counter}',
        now: () => now,
        logger: logger,
      );

  setUp(() {
    store = InMemoryJobStore();
    logger = _RecordingLogger();
    counter = 0;
  });

  group('encolado', () {
    test('guarda un trabajo de producto con los parámetros de la RPC', () async {
      final result = await build().enqueue(_data, ownerId: _user);

      expect(result.isSuccess, isTrue);
      final job = (await store.list()).single;
      expect(job.id, 'prod-1');
      expect(job.type, JobType.product);
      expect(job.lane, JobLane.data);
      expect(job.ownerId, _user);
      expect(job.state, JobState.pending);
      expect(job.dependsOn, isEmpty);
      expect(job.payload, {
        'p_reporte_id': 55,
        'p_item_id': 3,
        'p_cantidad_usada': 2.5,
        'p_nombre_snapshot': 'Cloro',
        'p_marca_snapshot': 'Acme',
        'p_added_at': now.toUtc().toIso8601String(),
      });
    });

    test('la hora viaja con zona (UTC), no como texto local', () async {
      await build().enqueue(_data, ownerId: _user);

      final addedAt =
          (await store.list()).single.payload['p_added_at']! as String;
      expect(addedAt, endsWith('Z'));
      expect(DateTime.parse(addedAt).isAtSameMomentAs(now), isTrue);
    });

    test('dos productos seguidos son dos trabajos con ids distintos', () async {
      final enqueuer = build();

      await enqueuer.enqueue(_data, ownerId: _user);
      await enqueuer.enqueue(_data, ownerId: _user);

      final jobs = await store.list();
      expect(jobs.map((j) => j.id).toSet(), {'prod-1', 'prod-2'});
    });

    test('el id por defecto es un UUID v7 distinto en cada llamada', () async {
      final enqueuer = ProductJobEnqueuer(jobStore: () => store);

      await Future.wait([
        enqueuer.enqueue(_data, ownerId: _user),
        enqueuer.enqueue(_data, ownerId: _user),
      ]);

      final ids = (await store.list()).map((j) => j.id).toList();
      expect(ids, hasLength(2));
      expect(ids.toSet(), hasLength(2));
      final uuid = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
        r'[0-9a-f]{12}$',
      );
      expect(ids.every(uuid.hasMatch), isTrue);
    });
  });

  group('si no se puede guardar, no se pierde en silencio', () {
    test('sin almacén (el motor no arrancó): falla con un aviso claro', () async {
      final result = await build(jobStore: () => null).enqueue(
        _data,
        ownerId: _user,
      );

      expect(result.isFailure, isTrue);
      expect(result.error.message, productNotSavedMessage);
      expect(logger.errors, ['product_enqueue_no_store']);
    });

    test('el almacén falla: devuelve la falla y no lanza', () async {
      final result = await build(jobStore: _ThrowingStore.new).enqueue(
        _data,
        ownerId: _user,
      );

      expect(result.isFailure, isTrue);
      expect(result.error.message, productNotSavedMessage);
      expect(logger.errors, ['product_enqueue_failed']);
    });

    test('el aviso dice qué pasa y qué hacer', () {
      expect(productNotSavedMessage, contains('No pudimos guardar'));
      expect(productNotSavedMessage, contains('volvé a abrir la app'));
    });
  });

  group('de punta a punta con el motor y el transporte reales', () {
    late FakeClock clock;
    late FakeSession session;
    late SyncEngine engine;
    late _Calls calls;
    late Future<Object?> Function() respond;

    setUp(() {
      clock = FakeClock();
      session = FakeSession(_user);
      calls = _Calls();
      respond = () async => {'success': true, 'idempotent': false};
      engine = SyncEngine(
        store: store,
        transport: SupabaseJobTransport(
          invoke: (schema, function, params) {
            expect(schema, 'pileteria');
            calls.list.add((function: function, params: params));
            return respond();
          },
          session: session,
          lookup: store.get,
        ),
        session: session,
        clock: clock,
      );
    });

    tearDown(() async {
      await engine.dispose();
      session.dispose();
    });

    test('sale por add_product_to_report con su id como clave', () async {
      await build().enqueue(_data, ownerId: _user);

      await engine.syncNow();

      final job = (await store.list()).single;
      expect(job.state, JobState.done);
      expect(calls.list, hasLength(1));
      expect(calls.list.single.function, 'add_product_to_report');
      expect(calls.list.single.params, {
        'p_reporte_id': 55,
        'p_item_id': 3,
        'p_cantidad_usada': 2.5,
        'p_nombre_snapshot': 'Cloro',
        'p_marca_snapshot': 'Acme',
        'p_added_at': now.toUtc().toIso8601String(),
        'p_client_local_id': 'prod-1',
      });
    });

    test('D-29: tras 7 errores de red sigue pendiente y reintenta con la misma '
        'clave hasta que sale', () async {
      var attempts = 0;
      respond = () async {
        attempts++;
        if (attempts <= 7) throw const SocketException('sin señal');
        return {'success': true, 'idempotent': false};
      };
      await build().enqueue(_data, ownerId: _user);

      await engine.syncNow();
      for (var i = 0; i < 12 && attempts <= 7; i++) {
        clock.advance(const Duration(minutes: 6));
        await Future<void>.delayed(Duration.zero);
        await engine.settled;
      }

      expect(attempts, 8);
      final job = (await store.list()).single;
      expect(job.state, JobState.done);
      expect(
        calls.list.map((c) => c.params['p_client_local_id']).toSet(),
        {'prod-1'},
      );
    });

    test('un rechazo definitivo queda visible como inválido, sin reintentar',
        () async {
      respond = () async => {
        'success': false,
        'error': 'EXPIRED',
        'message': 'Pasaron más de 24 horas',
      };
      await build().enqueue(_data, ownerId: _user);

      await engine.syncNow();
      clock.advance(const Duration(minutes: 30));
      await Future<void>.delayed(Duration.zero);
      await engine.settled;

      final job = (await store.list()).single;
      expect(job.state, JobState.invalid);
      expect(job.lastError?.code, 'EXPIRED');
      expect(calls.list, hasLength(1));
    });

    test('otro usuario no envía el producto de este', () async {
      await build().enqueue(_data, ownerId: _user);
      session.setUser('piletero-2');

      await engine.syncNow();

      expect(calls.list, isEmpty);
      expect((await store.list()).single.state, JobState.pending);
    });

    test('«ya estaba» del servidor cuenta como hecho', () async {
      respond = () async => {'success': true, 'idempotent': true};
      await build().enqueue(_data, ownerId: _user);

      await engine.syncNow();

      expect((await store.list()).single.state, JobState.done);
    });
  });
}
