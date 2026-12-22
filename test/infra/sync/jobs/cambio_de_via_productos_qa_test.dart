// test/infra/sync/jobs/cambio_de_via_productos_qa_test.dart
//
// QA de SYNC-25 (mobile#33, PR #104): casos límite del cambio de vía de los
// productos agregados, con el almacén Hive real: sobrevivir a que la app se
// cierre, datos límite, acciones superpuestas, fallas a mitad y privacidad.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/repositories/report_repository.dart';
import 'package:gpg/infra/sync/adapters/supabase_job_transport.dart';
import 'package:gpg/infra/sync/jobs/product_job_enqueuer.dart';
import 'package:gpg/infra/sync/store/hive_job_store.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _user = 'piletero-qa';

AddProductData _data({
  int reporteId = 77,
  int itemId = 4,
  double cantidad = 1.5,
  String nombre = 'Cloro granulado',
  String marca = 'Acme',
}) => AddProductData(
  reporteId: reporteId,
  itemId: itemId,
  cantidadUsada: cantidad,
  nombreSnapshot: nombre,
  marcaSnapshot: marca,
);

/// Guarda todo lo que se loguea (mensaje y contexto) para mirar que no salga
/// ningún dato del piletero.
class _TapLogger implements LoggerPort {
  final List<String> lines = [];

  void _add(String level, String message, Object? exception, Map? ctx) =>
      lines.add('$level $message ${exception ?? ''} ${ctx ?? ''}');

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) =>
      _add('debug', message, null, ctx);

  @override
  void info(String message, {Map<String, dynamic>? ctx}) =>
      _add('info', message, null, ctx);

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      _add('warn', message, null, ctx);

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => _add('error', message, exception, ctx);
}

/// Falla la primera vez que se guarda y después anda: un disco que se libera.
final class _FlakyStore implements JobStore {
  _FlakyStore(this._inner);
  final JobStore _inner;
  int failuresLeft = 1;

  @override
  Future<SyncJob> enqueue(NewJob job) {
    if (failuresLeft > 0) {
      failuresLeft--;
      throw const FileSystemException(
        'disco lleno para $_user (correo@ejemplo.com)',
      );
    }
    return _inner.enqueue(job);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late HiveJobStore store;
  var created = 0;

  Future<HiveJobStore> open() async =>
      (await HiveJobStore.open(directoryPath: dir.path)).store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qa_prod_${created++}_');
    Hive.init(dir.path);
    store = await open();
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('el producto sobrevive a que la app se cierre', () {
    test(
      'guardado y reabierto el almacén, sigue pendiente con su payload',
      () async {
        final enqueuer = ProductJobEnqueuer(jobStore: () => store);
        final result = await enqueuer.enqueue(_data(), ownerId: _user);
        expect(result.isSuccess, isTrue);

        await store.close();
        store = await open();

        final jobs = await store.list(ownerId: _user);
        expect(jobs, hasLength(1));
        expect(jobs.single.type, JobType.product);
        expect(jobs.single.state, JobState.pending);
        expect(jobs.single.payload['p_reporte_id'], 77);
        expect(jobs.single.payload['p_cantidad_usada'], 1.5);
      },
    );

    test(
      'reabierto, el motor lo envía con la misma clave de idempotencia',
      () async {
        final enqueuer = ProductJobEnqueuer(jobStore: () => store);
        await enqueuer.enqueue(_data(), ownerId: _user);
        final id = (await store.list()).single.id;

        await store.close();
        store = await open();

        final clock = FakeClock();
        final session = FakeSession(_user);
        final sent = <Map<String, Object?>>[];
        final engine = SyncEngine(
          store: store,
          transport: SupabaseJobTransport(
            invoke: (schema, function, params) async {
              sent.add({'function': function, ...params});
              return {'success': true, 'idempotent': false};
            },
            session: session,
            lookup: store.get,
          ),
          session: session,
          clock: clock,
        );
        addTearDown(() async {
          await engine.dispose();
          session.dispose();
        });

        await engine.syncNow();

        expect(sent, hasLength(1));
        expect(sent.single['function'], 'add_product_to_report');
        expect(sent.single['p_client_local_id'], id);
        expect((await store.get(id))!.state, JobState.done);
      },
    );
  });

  group('datos límite', () {
    test(
      'nombre muy largo, emoji y caracteres especiales llegan intactos',
      () async {
        final nombre = 'Ácido muriático 🧪 «50 %» "x" \\ \n ${'ñ' * 5000}';
        final marca = '<b>Marca</b> & Cía 🏊‍♂️';
        final enqueuer = ProductJobEnqueuer(jobStore: () => store);

        final result = await enqueuer.enqueue(
          _data(nombre: nombre, marca: marca),
          ownerId: _user,
        );
        expect(result.isSuccess, isTrue);

        await store.close();
        store = await open();
        final payload = (await store.list()).single.payload;
        expect(payload['p_nombre_snapshot'], nombre);
        expect(payload['p_marca_snapshot'], marca);
      },
    );

    test('marca vacía viaja vacía, no como texto «null»', () async {
      final enqueuer = ProductJobEnqueuer(jobStore: () => store);
      await enqueuer.enqueue(_data(marca: ''), ownerId: _user);

      final payload = (await store.list()).single.payload;
      expect(payload['p_marca_snapshot'], '');
    });

    test('cantidades con decimales y muy chicas no se redondean', () async {
      final enqueuer = ProductJobEnqueuer(jobStore: () => store);
      await enqueuer.enqueue(_data(cantidad: 0.01), ownerId: _user);
      await enqueuer.enqueue(_data(cantidad: 12345.67), ownerId: _user);

      final cantidades = (await store.list())
          .map((j) => j.payload['p_cantidad_usada'])
          .toList();
      expect(cantidades, containsAll(<Object>[0.01, 12345.67]));
    });
  });

  group('acciones superpuestas y fallas a mitad', () {
    test(
      'diez agregados a la vez: diez trabajos, ids distintos, ninguno se pierde',
      () async {
        final enqueuer = ProductJobEnqueuer(jobStore: () => store);

        final results = await Future.wait([
          for (var i = 0; i < 10; i++)
            enqueuer.enqueue(_data(itemId: i), ownerId: _user),
        ]);

        expect(results.every((r) => r.isSuccess), isTrue);
        final jobs = await store.list();
        expect(jobs, hasLength(10));
        expect(jobs.map((j) => j.id).toSet(), hasLength(10));
        expect(jobs.map((j) => j.payload['p_item_id']).toSet(), {
          for (var i = 0; i < 10; i++) i,
        });
      },
    );

    test(
      'el mismo producto dos veces seguidas son dos trabajos (dos agregados reales)',
      () async {
        final enqueuer = ProductJobEnqueuer(jobStore: () => store);
        await enqueuer.enqueue(_data(), ownerId: _user);
        await enqueuer.enqueue(_data(), ownerId: _user);

        expect(await store.list(), hasLength(2));
      },
    );

    test(
      'si el disco falla una vez, el próximo intento anda (nada queda trabado)',
      () async {
        final flaky = _FlakyStore(store);
        final enqueuer = ProductJobEnqueuer(jobStore: () => flaky);

        final first = await enqueuer.enqueue(_data(), ownerId: _user);
        expect(first.isSuccess, isFalse);
        expect(await store.list(), isEmpty);

        final second = await enqueuer.enqueue(_data(), ownerId: _user);
        expect(second.isSuccess, isTrue);
        expect(await store.list(), hasLength(1));
      },
    );

    test(
      'el motor arranca tarde: el almacén que antes faltaba se lee en cada llamada',
      () async {
        JobStore? current;
        final enqueuer = ProductJobEnqueuer(jobStore: () => current);

        expect(
          (await enqueuer.enqueue(_data(), ownerId: _user)).isSuccess,
          isFalse,
        );
        current = store;
        expect(
          (await enqueuer.enqueue(_data(), ownerId: _user)).isSuccess,
          isTrue,
        );
      },
    );
  });

  group('privacidad', () {
    test(
      'ningún log lleva el nombre del producto, la marca ni el usuario',
      () async {
        final logger = _TapLogger();
        final enqueuer = ProductJobEnqueuer(
          jobStore: () => store,
          logger: logger,
        );
        await enqueuer.enqueue(
          _data(nombre: 'Producto-Secreto', marca: 'Marca-Secreta'),
          ownerId: _user,
        );
        await ProductJobEnqueuer(jobStore: () => null, logger: logger).enqueue(
          _data(nombre: 'Producto-Secreto', marca: 'Marca-Secreta'),
          ownerId: _user,
        );

        final all = logger.lines.join('\n');
        expect(all, isNot(contains('Producto-Secreto')));
        expect(all, isNot(contains('Marca-Secreta')));
        expect(all, isNot(contains(_user)));
      },
    );

    test('el aviso al piletero no repite el texto técnico del error', () async {
      final enqueuer = ProductJobEnqueuer(jobStore: () => _FlakyStore(store));

      final result = await enqueuer.enqueue(_data(), ownerId: _user);

      final message = result.when(
        success: (_) => '',
        failure: (f) => f.message,
      );
      expect(message, productNotSavedMessage);
      expect(message, isNot(contains('correo@ejemplo.com')));
      expect(message, isNot(contains('FileSystemException')));
    });
  });

  group('salida para un producto rechazado', () {
    // El producto rechazado (p. ej. vencida la ventana para agregar) queda
    // `invalid`, cuenta como «pide atención» y bloquea el cierre de sesión. La
    // salida (mobile#73, M-39b): Configuración → «Cola de Envío» abre la
    // pantalla «Sincronización», que lo muestra con «Reintentar» y «Descartar»,
    // y el aviso de cierre de sesión manda ahí.
    test(
      'hay una pantalla alcanzable donde reintentar o descartar un producto del motor',
      () {
        final settings = File(
          'lib/presentation/features/settings/views/settings_view.dart',
        ).readAsStringSync();
        final opener = File(
          'lib/presentation/features/sync/open_sync_screen.dart',
        ).readAsStringSync();

        expect(settings, contains('SyncEntry('));
        expect(settings, contains('openSyncScreen('));
        expect(opener, contains('SyncView.open('));
        expect(opener, contains('sl.syncStatus'));
      },
    );

    test('el aviso de cierre de sesión lleva a esa pantalla', () {
      final settings = File(
        'lib/presentation/features/settings/views/settings_view.dart',
      ).readAsStringSync();

      expect(settings, contains('onSeePending: () => openSyncScreen(context)'));
    });
  });
}
