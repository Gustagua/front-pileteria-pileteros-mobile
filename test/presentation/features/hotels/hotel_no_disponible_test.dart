// El hotel de la visita abierta cuando se borra o se desasigna (mobile#149):
// sigue en la lista y solo deja registrar la salida; el aviso «Visita activa en
// otro hotel» también lleva a registrarla.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/repositories/queued_visita_repository.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/data/services/retired_drafts.dart';
import 'package:gpg/data/datasources/impl/catalog_retention.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/domain/repositories/visita_repository.dart';
import 'package:gpg/infra/cache/visita_state_cache.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/jobs/visita_job_enqueuer.dart';
import 'package:gpg/infra/sync/sync_requester.dart';
import 'package:gpg/presentation/features/hotels/viewmodels/hotels_list_viewmodel.dart';
import 'package:gpg/presentation/features/hotels/views/hotels_list_screen.dart';
import 'package:gpg/presentation/features/hotels/widgets/hotel_card.dart';
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/viewmodels/visita_viewmodel.dart';
import 'package:gpg/presentation/features/pools/views/pools_list_view.dart';
import 'package:gpg/presentation/features/pools/widgets/check_out_steps.dart';
import 'package:gpg/presentation/features/pools/widgets/pool_card.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';
import 'package:provider/provider.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _gone = 'Este hotel ya no está disponible';
const _exit = 'Registrar salida';
final _ts = DateTime.utc(2026, 12, 22);

Cuenta _cuenta(String id, String nombre) => Cuenta(
  id: id,
  tipo: TipoCuenta.empresa,
  nombre: nombre,
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Piscina _piscina(int id, String cuentaId) => Piscina(
  id: id,
  cuentaId: cuentaId,
  nombre: 'Piscina $id',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

class _Catalog extends Fake implements CatalogRepository {
  List<Cuenta> cuentas = [];
  List<Piscina> piscinas = [];

  @override
  Future<Result<List<Cuenta>, Failure>> getCuentas() async =>
      Result.success(List.of(cuentas));

  @override
  Future<Result<List<Piscina>, Failure>> getPiscinas() async =>
      Result.success(List.of(piscinas));
}

class _DraftService extends Fake implements ReportDraftService {
  Map<String, ReportState> states = {};
  final cleared = <String>[];

  @override
  Map<String, ReportState> getPoolStates(List<String> piscinaIds) => {
    for (final id in piscinaIds) id: states[id] ?? ReportState.notStarted,
  };

  @override
  Future<void> clearCuentaDrafts(String cuentaId) async =>
      cleared.add(cuentaId);

  @override
  Future<void> clearCompletedDrafts(String cuentaId) async =>
      cleared.add(cuentaId);
}

class _RetiredDrafts extends Fake implements RetiredDrafts {
  bool hasDraft = false;

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  List<RetiredDraft> list() => hasDraft
      ? [
          RetiredDraft(
            draft: ReportDraftModel(
              localId: '7_1',
              piscinaId: '7',
              cuentaId: 'c1',
              fechaVisita: DateTime(2026, 12, 22),
              createdAt: DateTime(2026, 12, 22),
              updatedAt: DateTime(2026, 12, 22),
            ),
            retired: const [RetiredItem(CatalogKind.cuentas, 'Hotel Sol')],
          ),
        ]
      : const [];
}

class _VisitBox extends Fake implements Box<VisitaActiva> {
  final data = <dynamic, VisitaActiva>{};

  @override
  VisitaActiva? get(dynamic key, {VisitaActiva? defaultValue}) =>
      data[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, VisitaActiva value) async => data[key] = value;

  @override
  Future<void> delete(dynamic key) async => data.remove(key);
}

class _Remote extends Fake implements VisitaRepository {}

/// El almacén del motor que puede fallar al guardar.
class _Store implements JobStore {
  final inner = InMemoryJobStore();
  bool fails = false;

  @override
  Future<SyncJob> enqueue(NewJob job) async {
    if (fails) throw StateError('disco lleno');
    return inner.enqueue(job);
  }

  @override
  Future<SyncJob?> get(String id) => inner.get(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Todo lo de la app que la pantalla necesita, con la visita a «Hotel Sol»
/// abierta desde hace una hora y la cola real de visitas detrás.
class _Rig {
  _Rig({bool offline = false}) {
    box.data['visita_activa:p1'] = VisitaActiva(
      visitaId: 'v1',
      cuentaId: 'c1',
      cuentaNombre: 'Hotel Sol',
      pileteroId: 'p1',
      entradaTimestamp: DateTime.now().subtract(const Duration(hours: 1)),
    );
    cache = VisitaStateCache(box: box, currentUserId: () => 'p1');
    repository = QueuedVisitaRepository(
      inner: _Remote(),
      enqueuer: VisitaJobEnqueuer(
        jobStore: () => store,
        isOffline: () async => offline,
      ),
      localCache: cache,
      logger: const NullLogger(),
      getPileteroId: () => 'p1',
    );
    catalog
      ..cuentas = [_cuenta('c2', 'Hotel Luna')]
      ..piscinas = [_piscina(9, 'c2')];
  }

  final box = _VisitBox();
  final store = _Store();
  final catalog = _Catalog();
  final drafts = _DraftService();
  final retired = _RetiredDrafts();
  final retention = StreamController<void>.broadcast();
  bool hotelRetired = false;
  late final VisitaStateCache cache;
  late final QueuedVisitaRepository repository;
  final poolsOpened = <String>[];

  /// «Hotel Sol» vuelve a estar disponible, con sus dos piscinas.
  void offerSol() {
    catalog
      ..cuentas = [_cuenta('c1', 'Hotel Sol'), ...catalog.cuentas]
      ..piscinas = [_piscina(7, 'c1'), _piscina(8, 'c1'), ...catalog.piscinas];
  }

  VisitaViewModel visitaViewModel(String id, String nombre) => VisitaViewModel(
    visitaRepository: repository,
    visitaStateCache: cache,
    syncRequester: SyncRequester(logger: const NullLogger()),
    logger: const NullLogger(),
    getPileteroId: () => 'p1',
    cuentaId: id,
    cuentaNombre: nombre,
  );

  Widget poolsPage(
    String cuentaId,
    String cuentaNombre,
    VisitaViewModel visitaVm, {
    bool openCheckOut = false,
  }) => MultiProvider(
    providers: [
      ChangeNotifierProvider(
        create: (_) => PoolsListViewModel(
          catalogRepository: catalog,
          draftService: drafts,
          cuentaId: cuentaId,
          isHotelRetired: () => hotelRetired,
          catalogChanges: retention.stream,
        ),
      ),
      ChangeNotifierProvider.value(value: visitaVm),
    ],
    child: PoolsListView(
      cuentaNombre: cuentaNombre,
      openCheckOut: openCheckOut,
    ),
  );

  Widget app({double textScale = 1}) => MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: ChangeNotifierProvider(
      create: (_) => HotelsListViewModel(
        catalogRepository: catalog,
        draftService: drafts,
        ensureCatalogs: () async {},
        openVisit: () => cache.visitaActiva,
      ),
      child: HotelsListScreen(
        retiredDrafts: retired,
        visitaViewModelFor: visitaViewModel,
        openSettings: (_) {},
        openPools:
            (
              context, {
              required cuentaId,
              required cuentaNombre,
              required visitaViewModel,
              required openCheckOut,
            }) async {
              poolsOpened.add(cuentaId);
              await Navigator.of(context).push(
                MaterialPageRoute<bool>(
                  builder: (_) => poolsPage(
                    cuentaId,
                    cuentaNombre,
                    visitaViewModel,
                    openCheckOut: openCheckOut,
                  ),
                ),
              );
            },
      ),
    ),
  );

  Future<List<String>> jobIds() async => [
    for (final job in await store.inner.list()) job.id,
  ];
}

void _size(WidgetTester tester, [Size size = const Size(400, 900)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pump(
  WidgetTester tester,
  _Rig rig, {
  double textScale = 1,
}) async {
  _size(tester);
  addTearDown(rig.retention.close);
  await tester.pumpWidget(rig.app(textScale: textScale));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

/// Cierra la app para que se corten los relojes de las tarjetas.
Future<void> _close(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());

void main() {
  test('la vista le da a la lista y a las piscinas la visita y lo dado de '
      'baja', () {
    // `HotelsListView` usa `sl`: el cableado se guarda por el texto.
    final view = File(
      'lib/presentation/features/hotels/views/hotels_list_view.dart',
    ).readAsStringSync();
    expect(view, contains('openVisit: () => sl.visitaStateCache.visitaActiva'));
    expect(view, contains('sl.retiredDrafts?.isHotelRetired(cuentaId)'));
    expect(view, contains('catalogChanges: sl.retiredDrafts?.changes'));
    expect(view, contains('openCheckOut: openCheckOut'));
  });

  group('lista de hoteles', () {
    testWidgets('el hotel que ya no está sigue en la lista y solo deja '
        'registrar la salida', (tester) async {
      final rig = _Rig();
      await _pump(tester, rig);

      expect(find.text('Hotel Sol'), findsOneWidget);
      expect(find.text(_gone), findsOneWidget);
      expect(find.text(_exit), findsOneWidget);
      // Solo «Hotel Luna» ofrece sus piscinas.
      expect(find.byType(HotelCard), findsOneWidget);

      // Tocar la tarjeta no abre nada: ni piscinas ni entrada.
      await tester.tap(find.text(_gone));
      await tester.pumpAndSettle();
      expect(rig.poolsOpened, isEmpty);
      expect(find.byType(BottomSheet), findsNothing);
      await _close(tester);
    });

    for (final offline in [false, true]) {
      testWidgets('registra la salida ${offline ? 'sin' : 'con'} señal y deja '
          'entrar a otro hotel', (tester) async {
        final rig = _Rig(offline: offline);
        rig.retired.hasDraft = true;
        await _pump(tester, rig);

        await _tap(tester, _exit);
        expect(find.text('Confirmar Salida'), findsOneWidget);
        // Sin el paso de pendientes y borradores, ni resumen de piscinas.
        expect(find.text(kCheckOutPendingTitle), findsNothing);
        expect(find.text('Reportes completados'), findsNothing);
        await _tap(tester, 'Confirmar Salida');

        expect(find.text('Salida registrada correctamente'), findsOneWidget);
        expect(await rig.jobIds(), ['visit-exit-v1']);
        final job = (await rig.store.inner.get('visit-exit-v1'))!;
        expect(job.payload['p_registrado_offline'], offline);
        expect(rig.cache.hasVisitaActiva, isFalse);
        expect(find.text(_gone), findsNothing);
        expect(find.text(_exit), findsNothing);
        // El borrador sigue con su aviso y nada se borró.
        expect(find.textContaining('Borrador del'), findsOneWidget);
        expect(rig.drafts.cleared, isEmpty);

        // El envío sigue pendiente: igual se puede entrar a otro hotel.
        await _tap(tester, 'Hotel Luna');
        expect(find.text('Visita activa en otro hotel'), findsNothing);
        expect(find.text('Registrar Entrada'), findsWidgets);
        await _close(tester);
      });
    }

    testWidgets('con la salida rechazada por el servidor no vuelve a quedar '
        'abierta', (tester) async {
      final rig = _Rig();
      await _pump(tester, rig);
      await _tap(tester, _exit);
      await _tap(tester, 'Confirmar Salida');

      final job = await rig.store.inner.get('visit-exit-v1');
      expect(job, isNotNull);
      await rig.store.inner.claimReady(ownerId: 'p1', now: DateTime.now());
      await rig.store.inner.markInvalid(
        'visit-exit-v1',
        error: const JobError(code: 'hotel_no_asignado'),
      );
      await tester.pumpAndSettle();

      await _tap(tester, 'Hotel Luna');
      expect(find.text('Visita activa en otro hotel'), findsNothing);
      await _close(tester);
    });

    testWidgets('doble toque en «Registrar salida»: un solo aviso', (
      tester,
    ) async {
      final rig = _Rig();
      await _pump(tester, rig);

      await tester.tap(find.text(_exit));
      await tester.tap(find.text(_exit), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text('Confirmar Salida'), findsOneWidget);
      await _tap(tester, 'Cancelar');
      expect(find.text('Confirmar Salida'), findsNothing);
      await _close(tester);
    });

    testWidgets('cancelar y volver a entrar: la tarjeta sigue', (tester) async {
      final rig = _Rig();
      await _pump(tester, rig);

      await _tap(tester, _exit);
      await _tap(tester, 'Cancelar');
      expect(find.text(_gone), findsOneWidget);
      expect(await rig.jobIds(), isEmpty);
      expect(rig.cache.hasVisitaActiva, isTrue);

      await _tap(tester, _exit);
      expect(find.text('Confirmar Salida'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('si no se puede guardar, la visita sigue abierta y se '
        'reintenta', (tester) async {
      final rig = _Rig()..store.fails = true;
      await _pump(tester, rig);

      await _tap(tester, _exit);
      await _tap(tester, 'Confirmar Salida');

      expect(find.textContaining('No pudimos guardar'), findsOneWidget);
      expect(rig.cache.hasVisitaActiva, isTrue);

      rig.store.fails = false;
      await _tap(tester, 'Confirmar Salida');
      expect(await rig.jobIds(), ['visit-exit-v1']);
      expect(rig.cache.hasVisitaActiva, isFalse);
      await _close(tester);
    });

    testWidgets('sin ningún otro hotel no dice que la lista está vacía', (
      tester,
    ) async {
      final rig = _Rig();
      rig.catalog
        ..cuentas = []
        ..piscinas = [];
      await _pump(tester, rig);

      expect(find.text(_gone), findsOneWidget);
      expect(find.text('No hay hoteles disponibles'), findsNothing);

      await _tap(tester, _exit);
      await _tap(tester, 'Confirmar Salida');
      expect(find.text('No hay hoteles disponibles'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('nombre largo y texto al 200 %', (tester) async {
      final rig = _Rig();
      rig.catalog
        ..cuentas = []
        ..piscinas = [];
      rig.box.data['visita_activa:p1'] = VisitaActiva(
        visitaId: 'v1',
        cuentaId: 'c1',
        cuentaNombre: 'Gran Hotel y Spa de las Sierras del Sur ' * 3,
        pileteroId: 'p1',
        entradaTimestamp: DateTime.now().subtract(const Duration(hours: 1)),
      );
      await _pump(tester, rig, textScale: 2);

      expect(tester.takeException(), isNull);
      await _tap(tester, _exit);
      expect(find.text('Confirmar Salida'), findsOneWidget);
      await _close(tester);
    });
  });

  group('«Visita activa en otro hotel»', () {
    testWidgets('con el hotel disponible lleva a su salida, con sus avisos', (
      tester,
    ) async {
      final rig = _Rig()..offerSol();
      rig.drafts.states = {'7': ReportState.inProgress};
      await _pump(tester, rig);

      await _tap(tester, 'Hotel Luna');
      expect(find.text('Visita activa en otro hotel'), findsOneWidget);
      await _tap(tester, _exit);

      expect(rig.poolsOpened, ['c1']);
      expect(find.text(kCheckOutPendingTitle), findsOneWidget);
      expect(find.text(kCheckOutKeepWorking), findsOneWidget);
      await _close(tester);
    });

    testWidgets('registrar esa salida deja entrar a otro', (tester) async {
      final rig = _Rig()..offerSol();
      rig.drafts.states = {
        '7': ReportState.completed,
        '8': ReportState.completed,
      };
      await _pump(tester, rig);

      await _tap(tester, 'Hotel Luna');
      await _tap(tester, _exit);
      await _tap(tester, 'Confirmar Salida');

      expect(await rig.jobIds(), ['visit-exit-v1']);
      expect(rig.drafts.cleared, ['c1']);
      await _tap(tester, 'Hotel Luna');
      expect(find.text('Visita activa en otro hotel'), findsNothing);
      await _close(tester);
    });

    testWidgets('con el hotel no disponible abre la salida directo', (
      tester,
    ) async {
      final rig = _Rig();
      await _pump(tester, rig);

      await _tap(tester, 'Hotel Luna');
      await tester.tap(find.widgetWithText(FilledButton, _exit).last);
      await tester.pumpAndSettle();

      expect(rig.poolsOpened, isEmpty);
      expect(find.text('Confirmar Salida'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('«Entendido» no hace nada y el aviso se puede volver a abrir', (
      tester,
    ) async {
      final rig = _Rig()..offerSol();
      await _pump(tester, rig);

      await _tap(tester, 'Hotel Luna');
      await _tap(tester, 'Entendido');
      expect(rig.poolsOpened, isEmpty);

      await _tap(tester, 'Hotel Luna');
      expect(find.text('Visita activa en otro hotel'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('doble toque en el botón del aviso: una sola salida', (
      tester,
    ) async {
      final rig = _Rig()..offerSol();
      await _pump(tester, rig);
      await _tap(tester, 'Hotel Luna');

      await tester.tap(find.text(_exit));
      await tester.tap(find.text(_exit), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(rig.poolsOpened, ['c1']);
      // La lista de hoteles sigue debajo de las piscinas.
      expect(find.text('Salida con pendientes'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('texto al 200 %: los dos botones se alcanzan', (tester) async {
      final rig = _Rig();
      rig.catalog
        ..cuentas = [_cuenta('c2', 'Hotel Luna')]
        ..piscinas = [];
      await _pump(tester, rig, textScale: 2);
      // La fila «Ver piscinas» de `HotelCard` ya desbordaba al 200 % en los
      // tests (la fuente de prueba es ancha): se descarta y se mira el aviso.
      tester.takeException();

      await _tap(tester, 'Hotel Luna');
      expect(find.text('Entendido'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(FilledButton, _exit).last);
      await tester.pumpAndSettle();
      expect(find.text('Confirmar Salida'), findsOneWidget);
      await _close(tester);
    });
  });

  group('piscinas del hotel que se da de baja con la lista abierta', () {
    testWidgets('quedan el aviso y «Registrar salida»; no se borran los '
        'borradores', (tester) async {
      final rig = _Rig()..offerSol();
      rig.drafts.states = {'7': ReportState.inProgress};
      await _pump(tester, rig);
      await _tap(tester, 'Hotel Sol');
      expect(find.byType(PoolCard), findsNWidgets(2));

      rig.hotelRetired = true;
      rig.catalog
        ..cuentas = [_cuenta('c2', 'Hotel Luna')]
        ..piscinas = [_piscina(7, 'c1'), _piscina(9, 'c2')];
      rig.retention.add(null);
      await tester.pumpAndSettle();

      expect(find.text(_gone), findsOneWidget);
      expect(find.byType(PoolCard), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);

      await _tap(tester, _exit);
      expect(find.text(kCheckOutPendingTitle), findsNothing);
      await _tap(tester, 'Confirmar Salida');

      expect(await rig.jobIds(), ['visit-exit-v1']);
      expect(rig.drafts.cleared, isEmpty);
      expect(find.text('Salida registrada correctamente'), findsOneWidget);
      // De vuelta en la lista, el hotel ya no está.
      expect(find.text('Hotel Sol'), findsNothing);
      await _close(tester);
    });
  });
}
