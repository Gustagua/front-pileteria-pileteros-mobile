// El hotel de una visita abierta (mobile#149): mientras siga abierta no se
// borra del teléfono, aunque se borre o se desasigne en la web.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/catalog_reference_reader.dart';
import 'package:gpg/infra/cache/visita_state_cache.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/jobs/report_markers.dart';
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import '../../infra/sync/jobs/report_test_support.dart';
import 'catalog_sync_rig.dart';

final _ts = DateTime.utc(2026, 12, 22);

ReportDraftModel _draft() => ReportDraftModel(
  localId: '7_1',
  piscinaId: '7',
  cuentaId: 'c1',
  fechaVisita: _ts,
  observacionGeneral: 'agua turbia',
  status: DraftStatus.inProgress,
  createdAt: _ts,
  updatedAt: _ts,
  ownerId: kUserA,
);

void main() {
  late CatalogSyncRig rig;
  late Box<ReportDraftModel> drafts;
  late Box<dynamic> mappings;
  late Box<VisitaActiva> visits;
  late InMemoryJobStore store;

  setUp(() async {
    registerDraftAdapters();
    if (!Hive.isAdapterRegistered(65)) {
      Hive.registerAdapter(VisitaActivaAdapter());
    }
    store = InMemoryJobStore();
    rig = await CatalogSyncRig.open(
      references: () => CatalogReferenceReader(
        draftsBox: drafts,
        markers: ReportMarkers(mappings),
        jobStore: () => store,
        cuentaIdOfPiscina: rig.local.cuentaIdOfPiscina,
        openVisitCuentaIds: () => visits.values.map((v) => v.cuentaId),
      ).read(),
    );
    drafts = await Hive.openBox<ReportDraftModel>('report_drafts_box');
    mappings = await Hive.openBox<dynamic>('mappings');
    visits = await Hive.openBox<VisitaActiva>('visita_state_box');

    rig.server
      ..upsert('cuentas', cuentaJson('c1', nombre: 'Hotel Sol'))
      ..upsert('cuentas', cuentaJson('c2', nombre: 'Hotel Luna'))
      ..upsert('piscinas', piscinaJson(7, 'c1'))
      ..assign(kUserA, 'c1')
      ..assign(kUserA, 'c2');
    expect((await rig.repository.syncAll()).isSuccess, isTrue);
    expect(await rig.hoteles(), ['c1', 'c2']);
  });

  tearDown(() => rig.close());

  VisitaStateCache cache([String user = kUserA]) =>
      VisitaStateCache(box: visits, currentUserId: () => user);

  Future<void> openVisit({String user = kUserA}) =>
      cache(user).registrarEntrada(
        visitaId: 'v1',
        cuentaId: 'c1',
        cuentaNombre: 'Hotel Sol',
        pileteroId: user,
      );

  Future<void> enqueueExit() => store.enqueue(
    NewJob(
      id: 'visit-exit-v1',
      type: JobType.visitExit,
      ownerId: kUserA,
      createdAt: _ts,
      payload: const {'p_cuenta_id': 'c1'},
    ),
  );

  final changes = <String, void Function()>{
    'borrado': () {
      rig.server.remove('piscinas', {'id': 7});
      rig.server.remove('cuentas', {'id': 'c1'});
    },
    'desasignado': () => rig.server.unassign(kUserA, 'c1'),
  };

  for (final MapEntry(key: name, value: change) in changes.entries) {
    group('hotel $name con la visita abierta', () {
      test('queda en el teléfono sin ofrecerse; sin señal no cambia', () async {
        await openVisit();

        change();
        expect((await rig.repository.syncAll()).isSuccess, isTrue);

        expect(await rig.hoteles(), ['c2']);
        expect((await rig.local.getCuentaById('c1'))?.nombre, 'Hotel Sol');

        rig.server.offline = StateError('sin red');
        await rig.repository.syncAll();
        await rig.local.releaseRetired();

        expect(await rig.local.getCuentaById('c1'), isNotNull);
      });

      test('«Bajar todo» tampoco lo borra con la visita abierta', () async {
        await openVisit();

        change();
        expect((await rig.repository.forceResync()).isSuccess, isTrue);

        expect(await rig.hoteles(), ['c2']);
        expect((await rig.local.getCuentaById('c1'))?.nombre, 'Hotel Sol');
      });

      test('cerrada la visita y confirmado el envío, se borra', () async {
        await openVisit();
        change();
        await rig.repository.syncAll();

        // La salida queda en la cola: todavía lo nombra.
        await cache().registrarSalida();
        await enqueueExit();
        await rig.local.releaseRetired();
        expect(await rig.local.getCuentaById('c1'), isNotNull);

        await store.claimReady(ownerId: kUserA, now: DateTime.now());
        await store.markDone('visit-exit-v1', at: DateTime.now());
        await rig.local.releaseRetired();
        expect(await rig.local.getCuentaById('c1'), isNull);
      });

      test('con un borrador, sigue después de la salida', () async {
        await openVisit();
        await drafts.put(_draft().localId, _draft());
        change();
        await rig.repository.syncAll();

        await cache().registrarSalida();
        await rig.local.releaseRetired();

        expect(await rig.local.getCuentaById('c1'), isNotNull);
        expect(await rig.hoteles(), ['c2']);
        expect(drafts.get('7_1'), isNotNull);
      });
    });
  }

  test(
    'la visita abierta de otro usuario del teléfono también retiene',
    () async {
      await openVisit(user: kUserB);
      rig.server.remove('cuentas', {'id': 'c1'});

      await rig.repository.syncAll();

      expect(await rig.local.getCuentaById('c1'), isNotNull);
    },
  );

  test('sin visita ni nada que lo nombre, se borra como siempre', () async {
    rig.server.remove('piscinas', {'id': 7});
    rig.server.remove('cuentas', {'id': 'c1'});

    await rig.repository.syncAll();

    expect(await rig.local.getCuentaById('c1'), isNull);
  });
}
