// Arnés de QA de mobile#149: lo de la app que necesitan la lista de hoteles y
// las piscinas, con la visita a «Hotel Sol» abierta y la cola real detrás.

import 'dart:async';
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
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/viewmodels/visita_viewmodel.dart';
import 'package:gpg/presentation/features/pools/views/pools_list_view.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';
import 'package:provider/provider.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const kGone = 'Este hotel ya no está disponible';
const kExit = 'Registrar salida';
final kTs = DateTime.utc(2026, 12, 22);

Cuenta qaCuenta(String id, String nombre) => Cuenta(
  id: id,
  tipo: TipoCuenta.empresa,
  nombre: nombre,
  activo: true,
  createdAt: kTs,
  updatedAt: kTs,
);

Piscina qaPiscina(int id, String cuentaId) => Piscina(
  id: id,
  cuentaId: cuentaId,
  nombre: 'Piscina $id',
  activo: true,
  createdAt: kTs,
  updatedAt: kTs,
);

class QaCatalog extends Fake implements CatalogRepository {
  List<Cuenta> cuentas = [];
  List<Piscina> piscinas = [];

  @override
  Future<Result<List<Cuenta>, Failure>> getCuentas() async =>
      Result.success(List.of(cuentas));

  @override
  Future<Result<List<Piscina>, Failure>> getPiscinas() async =>
      Result.success(List.of(piscinas));
}

class QaDraftService extends Fake implements ReportDraftService {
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

class QaRetiredDrafts extends Fake implements RetiredDrafts {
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

class QaVisitBox extends Fake implements Box<VisitaActiva> {
  final data = <dynamic, VisitaActiva>{};

  @override
  VisitaActiva? get(dynamic key, {VisitaActiva? defaultValue}) =>
      data[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, VisitaActiva value) async => data[key] = value;

  @override
  Future<void> delete(dynamic key) async => data.remove(key);
}

class QaRemote extends Fake implements VisitaRepository {}

/// El almacén del motor que puede fallar al guardar.
class QaStore implements JobStore {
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
class QaRig {
  QaRig({bool offline = false}) {
    box.data['visita_activa:p1'] = VisitaActiva(
      visitaId: 'v1',
      cuentaId: 'c1',
      cuentaNombre: 'Hotel Sol',
      pileteroId: 'p1',
      entradaTimestamp: DateTime.now().subtract(const Duration(hours: 1)),
    );
    cache = VisitaStateCache(box: box, currentUserId: () => 'p1');
    repository = QueuedVisitaRepository(
      inner: QaRemote(),
      enqueuer: VisitaJobEnqueuer(
        jobStore: () => store,
        isOffline: () async => offline,
      ),
      localCache: cache,
      logger: const NullLogger(),
      getPileteroId: () => 'p1',
    );
    catalog
      ..cuentas = [qaCuenta('c2', 'Hotel Luna')]
      ..piscinas = [qaPiscina(9, 'c2')];
  }

  final box = QaVisitBox();
  final store = QaStore();
  final catalog = QaCatalog();
  final drafts = QaDraftService();
  final retired = QaRetiredDrafts();
  final retention = StreamController<void>.broadcast();
  bool hotelRetired = false;
  late final VisitaStateCache cache;
  late final QueuedVisitaRepository repository;
  final poolsOpened = <String>[];

  /// «Hotel Sol» vuelve a estar disponible, con sus dos piscinas.
  void offerSol() {
    catalog
      ..cuentas = [qaCuenta('c1', 'Hotel Sol'), ...catalog.cuentas]
      ..piscinas = [
        qaPiscina(7, 'c1'),
        qaPiscina(8, 'c1'),
        ...catalog.piscinas,
      ];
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

  Widget app({double textScale = 1, ThemeData? theme}) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme,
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

void qaSize(WidgetTester tester, [Size size = const Size(400, 900)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> qaPump(
  WidgetTester tester,
  QaRig rig, {
  double textScale = 1,
  ThemeData? theme,
  Size size = const Size(400, 900),
}) async {
  qaSize(tester, size);
  addTearDown(rig.retention.close);
  await tester.pumpWidget(rig.app(textScale: textScale, theme: theme));
  await tester.pumpAndSettle();
}

Future<void> qaTap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

/// Cierra la app para que se corten los relojes de las tarjetas.
Future<void> qaClose(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());
