// «Dado de baja» (mobile#146): lo que se borra en la web y todavía usa un
// borrador o un envío queda en el teléfono, sin ofrecerse, hasta que nada lo
// nombre.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/impl/catalog_retention.dart';
import 'package:gpg/data/services/catalog_reference_reader.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/data/services/retired_drafts.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/jobs/report_markers.dart';
import 'package:gpg/presentation/features/retired/retired_texts.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import '../../infra/sync/jobs/report_test_support.dart';
import 'catalog_sync_rig.dart';

final _ts = DateTime.utc(2026, 12, 22);

Cuenta _cuenta(String id) => Cuenta(
  id: id,
  tipo: TipoCuenta.empresa,
  nombre: 'Hotel Sol',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Piscina _piscina(int id) => Piscina(
  id: id,
  cuentaId: 'c1',
  nombre: 'Piscina $id',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Tarea _tarea(int id) => Tarea(
  id: id,
  nombre: 'Cepillado',
  orden: 0,
  requiereFoto: false,
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Item _item(int id) => Item(
  id: id,
  categoriaId: 1,
  nombre: 'Cloro',
  tipo: 'quimico',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

ReportDraftModel _draft({
  String id = '7_1766300000000',
  String owner = 'u1',
  DraftStatus status = DraftStatus.inProgress,
}) => ReportDraftModel(
  localId: id,
  piscinaId: '7',
  cuentaId: 'c1',
  fechaVisita: _ts,
  tareas: [DraftTareaItem(tareaId: '3', completada: true)],
  productos: [DraftProductoItem(productoId: '5', cantidad: 2)],
  observacionGeneral: 'agua turbia',
  status: status,
  createdAt: _ts,
  updatedAt: _ts,
  ownerId: owner,
);

void main() {
  late CatalogSyncRig rig;
  late Box<ReportDraftModel> drafts;
  late Box<dynamic> mappings;
  late InMemoryJobStore store;
  late CatalogRetention retention;
  late RetiredDrafts retired;
  late ReportDraftService draftService;
  late bool storeAvailable;
  String? shared;

  setUp(() async {
    registerDraftAdapters();
    store = InMemoryJobStore();
    storeAvailable = true;
    shared = null;
    rig = await CatalogSyncRig.open(
      references: () => CatalogReferenceReader(
        draftsBox: drafts,
        markers: ReportMarkers(mappings),
        jobStore: () => storeAvailable ? store : null,
        cuentaIdOfPiscina: rig.local.cuentaIdOfPiscina,
      ).read(),
    );
    drafts = await Hive.openBox<ReportDraftModel>('report_drafts_box');
    mappings = await Hive.openBox<dynamic>('mappings');
    // La misma caja de marcas que usa el datasource.
    retention = CatalogRetention(
      marks: Hive.box<dynamic>('catalog_retired_box'),
      references: () async => null,
    );
    draftService = ReportDraftService(
      draftsBox: drafts,
      currentUserId: () => 'u1',
    );
    retired = RetiredDrafts(
      catalog: rig.local,
      retention: retention,
      drafts: draftService,
      markers: ReportMarkers(mappings),
      resolvePhoto: (path) async => path,
      exportDirectory: () async => rig.dir.path,
      share: (path, subject) async => shared = path,
    );
    draftService.keepsDraft = (d) => retired.retiredIn(d).isNotEmpty;

    await rig.local.saveCuentas([_cuenta('c1')]);
    await rig.local.savePiscinas([_piscina(7), _piscina(8)]);
    await rig.local.saveTareas([_tarea(3)]);
    await rig.local.saveItems([_item(5)]);
  });

  tearDown(() => rig.close());

  Future<void> deleteAll() async {
    await rig.local.deletePiscina(7);
    await rig.local.deletePiscina(8);
    await rig.local.deleteTarea(3);
    await rig.local.deleteItem(5);
    await rig.local.deleteCuenta('c1');
  }

  test('lo que nombra un borrador queda, sin ofrecerse; el resto se borra',
      () async {
    await drafts.put(_draft().localId, _draft());

    await deleteAll();

    expect(await rig.local.getPiscinas(), isEmpty);
    expect(await rig.local.getCuentas(), isEmpty);
    expect(await rig.local.getTareas(), isEmpty);
    expect(await rig.local.getItems(), isEmpty);
    expect((await rig.local.getPiscinaById('7'))?.nombre, 'Piscina 7');
    expect(await rig.local.getPiscinaById('8'), isNull);
    expect((await rig.local.getCuentaById('c1'))?.nombre, 'Hotel Sol');
    expect(await rig.local.hasMinimalCatalog(), isFalse);
    expect(retired.retiredIn(_draft()).map(retiredMessage), [
      'Este hotel ya no está en el sistema: Hotel Sol',
      'Esta piscina ya no está en el sistema: Piscina 7',
      'Esta tarea ya no está en el sistema: Cepillado',
      'Este producto ya no está en el sistema: Cloro',
    ]);
    expect(retired.list().single.draft.localId, _draft().localId);
  });

  test('lo que nombra un envío de la cola queda; uno ya enviado no retiene',
      () async {
    await store.enqueue(
      NewJob(
        id: 'r1',
        type: JobType.report,
        ownerId: 'otro',
        createdAt: _ts,
        payload: const {
          'p_piscina_id': 7,
          'p_tareas': [
            {'tarea_id': 3},
          ],
          'p_items': [
            {'item_id': 5},
          ],
        },
      ),
    );

    await deleteAll();

    expect(await rig.local.getPiscinaById('7'), isNotNull);
    expect(await rig.local.getCuentaById('c1'), isNotNull);
    final job = (await store.get('r1'))!;
    expect(
      retiredSyncReason('pileta_no_asignada', retired.retiredInJob(job)),
      'Este hotel ya no está en el sistema: Hotel Sol\n'
      'Esta piscina ya no está en el sistema: Piscina 7',
    );
    expect(
      retiredSyncReason('producto_inexistente', retired.retiredInJob(job)),
      'Este producto ya no está en el sistema: Cloro',
    );
    expect(
      retiredSyncReason('dato_repetido', retired.retiredInJob(job)),
      isNull,
    );

    await store.discard('r1');
    await rig.local.releaseRetired();

    expect(await rig.local.getPiscinaById('7'), isNull);
    expect(await rig.local.getCuentaById('c1'), isNull);
    expect(retention.isEmpty, isTrue);
  });

  test('un borrador sin datos o ya confirmado no retiene nada', () async {
    await drafts.put('a', _draft(id: 'a', status: DraftStatus.complete));
    await ReportMarkers(mappings).markConfirmed('a', 'srv');

    await deleteAll();

    expect(await rig.local.getPiscinaById('7'), isNull);
    expect(retention.isEmpty, isTrue);
  });

  test('sin poder leer la cola no se borra nada', () async {
    storeAvailable = false;

    await deleteAll();

    expect(await rig.local.getPiscinaById('8'), isNotNull);
    expect(await rig.local.getPiscinas(), isEmpty);
    await rig.local.releaseRetired();
    expect(await rig.local.getPiscinaById('8'), isNotNull);

    storeAvailable = true;
    await rig.local.releaseRetired();
    expect(await rig.local.getPiscinaById('8'), isNull);
  });

  test('si el servidor lo vuelve a mandar, se ofrece otra vez', () async {
    await drafts.put(_draft().localId, _draft());
    await deleteAll();

    await rig.local.savePiscinas([_piscina(7)]);

    expect((await rig.local.getPiscinas()).single.id, 7);
    expect(
      retired.retiredIn(_draft()).map((r) => r.kind),
      isNot(contains(CatalogKind.piscinas)),
    );
  });

  test('cambiar de usuario conserva lo que nombra el borrador del anterior',
      () async {
    await drafts.put(_draft().localId, _draft());

    await rig.local.clearAll();

    expect((await rig.local.getPiscinaById('7'))?.nombre, 'Piscina 7');
    expect(await rig.local.getPiscinaById('8'), isNull);
    expect(await rig.local.getPiscinas(), isEmpty);
  });

  test('descartar las cargas de una salida no se lleva el borrador dado de baja',
      () async {
    final today = _draft(id: draftService.generateDraftKey('7'));
    await drafts.put(today.localId, today);
    await rig.local.deletePiscina(7);

    await draftService.clearCuentaDrafts('c1');

    expect(drafts.get(today.localId), isNotNull);
  });

  test('«Exportar» arma un ZIP con los datos y lo comparte', () async {
    await drafts.put(_draft().localId, _draft());
    await deleteAll();

    await retired.export(_draft().localId);

    final zip = ZipDecoder().decodeBytes(await File(shared!).readAsBytes());
    final data =
        jsonDecode(utf8.decode(zip.findFile('borrador/datos.json')!.content))
            as Map<String, dynamic>;
    expect((data['piscina'] as Map)['nombre'], 'Piscina 7');
    expect(data['observaciones'], 'agua turbia');
    expect((data['productos'] as List).single, {
      'nombre': 'Cloro',
      'cantidad': 2.0,
    });
  });

  test('«Descartar» borra el borrador y lo que ya nada nombra', () async {
    await drafts.put(_draft().localId, _draft());
    await deleteAll();

    await retired.discard(_draft().localId);

    expect(drafts.isEmpty, isTrue);
    expect(await rig.local.getPiscinaById('7'), isNull);
    expect(await rig.local.getCuentaById('c1'), isNull);
    expect(retired.list(), isEmpty);
  });

  test('el borrador de otro usuario no se lista, ni se abre ni se descarta',
      () async {
    final other = _draft(owner: 'u2');
    await drafts.put(other.localId, other);
    await deleteAll();

    expect(retired.list(), isEmpty);
    expect(await retired.details(other.localId), isNull);
    await retired.discard(other.localId);
    expect(drafts.get(other.localId), isNotNull);
  });
}
