// test/data/services/borradores_con_dueno_test.dart
//
// mobile#102: cada borrador de reporte tiene dueño (el usuario que lo creó) y
// solo lo ve, lo edita y lo envía ese usuario. Al cerrar sesión no se borra
// nada: vuelve a verlo el mismo usuario cuando entra de nuevo.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/impl/report_local_datasource_impl.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import '../../infra/sync/jobs/report_test_support.dart';

const _a = 'piletero-a';
const _b = 'piletero-b';

void main() {
  late Directory dir;
  late Box<ReportDraftModel> box;
  late Box<dynamic> mappings;
  late String? user;
  late ReportDraftService service;
  late ReportLocalDataSourceImpl local;

  setUpAll(registerDraftAdapters);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('borradores_dueno_test_');
    Hive.init(dir.path);
    box = await Hive.openBox<ReportDraftModel>('drafts');
    mappings = await Hive.openBox<dynamic>('mappings');
    user = _a;
    service = ReportDraftService(draftsBox: box, currentUserId: () => user);
    local = ReportLocalDataSourceImpl(
      draftsBox: box,
      mappingsBox: mappings,
      currentUserId: () => user,
    );
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<ReportDraftModel> saveAs(String? who, {String piscina = '7'}) {
    user = who;
    return service.saveDraft(
      piscinaId: piscina,
      cuentaId: 'c1',
      observacionGeneral: 'Agua verde',
    );
  }

  group('ReportDraftService', () {
    test('el borrador nuevo guarda al usuario que lo creó', () async {
      final draft = await saveAs(_a);

      expect(draft.ownerId, _a);
      expect(box.get(draft.localId)!.ownerId, _a);
    });

    test('A guarda un borrador, cierra sesión, entra B y no lo ve; vuelve A y '
        'sí lo ve', () async {
      final draft = await saveAs(_a);

      // Cierra sesión: no se borra nada, pero sin sesión no hay nada a la vista.
      user = null;
      expect(box.length, 1);
      expect(service.getDraft('7'), isNull);
      expect(service.getAllStats()['total'], 0);

      // Entra B: no ve el borrador de A por ninguna vía.
      user = _b;
      expect(service.getDraft('7'), isNull);
      expect(service.getDraftByKey(draft.localId), isNull);
      expect(service.getDraftsByCuenta('c1'), isEmpty);
      expect(service.getReportState('7'), ReportState.notStarted);
      expect(service.getPoolStates(['7'])['7'], ReportState.notStarted);
      expect(service.hasPendingReports('c1'), isFalse);
      expect(service.getAllStats(), {
        'notStarted': 0,
        'inProgress': 0,
        'completed': 0,
        'total': 0,
      });
      expect(service.getAllDrafts(), isEmpty);
      expect(box.length, 1, reason: 'el borrador de A sigue guardado');

      // Vuelve A: lo ve, con sus datos.
      user = _a;
      final back = service.getDraft('7');
      expect(back, isNotNull);
      expect(back!.localId, draft.localId);
      expect(back.observacionGeneral, 'Agua verde');
      expect(service.getReportState('7'), ReportState.inProgress);
      expect(service.getDraftsByCuenta('c1'), hasLength(1));
      expect(service.getAllStats()['inProgress'], 1);
    });

    test('B guarda su propio borrador de la misma piscina sin pisar el de A',
        () async {
      final a = await saveAs(_a);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final b = await saveAs(_b);

      expect(b.localId, isNot(a.localId));
      expect(b.ownerId, _b);
      expect(service.getDraft('7')!.localId, b.localId);
      user = _a;
      expect(service.getDraft('7')!.localId, a.localId);
      expect(box.length, 2);
    });

    test('B no puede borrar ni pisar el borrador de A', () async {
      final a = await saveAs(_a);
      user = _b;

      await service.deleteDraft(a.localId);
      await service.clearCuentaDrafts('c1');
      expect(box.get(a.localId), isNotNull);
      await expectLater(
        service.saveDraftModel(a.copyWith(observacionGeneral: 'de B')),
        throwsStateError,
      );
      expect(box.get(a.localId)!.observacionGeneral, 'Agua verde');

      // Marcar como enviado tampoco toca el de A.
      await service.markCompleted('7');
      expect(box.get(a.localId)!.status, isNot(DraftStatus.complete));
    });

    test('sin sesión no se puede guardar un borrador', () async {
      user = null;

      await expectLater(
        service.saveDraft(piscinaId: '7', cuentaId: 'c1'),
        throwsStateError,
      );
      expect(box.isEmpty, isTrue);
    });

    test('el borrador sigue siendo de A después de editarlo', () async {
      await saveAs(_a);
      final edited = await service.saveDraft(
        piscinaId: '7',
        cuentaId: 'c1',
        observacionGeneral: 'Agua clara',
      );

      expect(edited.ownerId, _a);
      expect(box.length, 1);
    });
  });

  group('borradores de antes de tener dueño', () {
    Future<void> putLegacy(String id) =>
        box.put(id, ReportDraftModel(
          localId: id,
          piscinaId: '7',
          cuentaId: 'c1',
          fechaVisita: DateTime.now(),
          createdAt: DateTime.now(),
          updatedAt: DateTime(2026, 12, 1),
          status: DraftStatus.inProgress,
        ));

    test('sin dueño no se ven hasta que un usuario los hereda', () async {
      final id = service.generateDraftKey('7');
      await putLegacy(id);

      expect(service.getDraft('7'), isNull);
      expect(service.getDraftByKey(id), isNull);
      expect(await local.getLocalReportes(), isEmpty);
    });

    test('el primer usuario que inicia sesión los hereda y los ve', () async {
      final id = service.generateDraftKey('7');
      await putLegacy(id);

      user = _a;
      final adopted = await service.adoptUnowned();

      expect(adopted, 1);
      final draft = service.getDraft('7');
      expect(draft, isNotNull);
      expect(draft!.ownerId, _a);
      expect(draft.updatedAt, DateTime(2026, 12, 1),
          reason: 'heredar no cambia la fecha de edición');
      expect(box.get(id)!.ownerId, _a);
    });

    test('un segundo usuario no se los lleva ni ve los del primero', () async {
      final id = service.generateDraftKey('7');
      await putLegacy(id);
      user = _a;
      await service.adoptUnowned();

      user = _b;
      expect(await service.adoptUnowned(), 0);
      expect(service.getDraft('7'), isNull);
      expect(box.get(id)!.ownerId, _a);
    });

    test('repetir la herencia no cambia nada', () async {
      final id = service.generateDraftKey('7');
      await putLegacy(id);
      user = _a;

      await service.adoptUnowned();
      expect(await service.adoptUnowned(), 0);
      expect(box.get(id)!.ownerId, _a);
    });

    test('sin sesión no hereda nadie', () async {
      final id = service.generateDraftKey('7');
      await putLegacy(id);
      user = null;

      expect(await service.adoptUnowned(), 0);
      expect(box.get(id)!.ownerId, isNull);
    });

    test('el dueño sobrevive a cerrar y volver a abrir el almacén', () async {
      final draft = await saveAs(_a);
      await box.close();

      box = await Hive.openBox<ReportDraftModel>('drafts');
      service = ReportDraftService(draftsBox: box, currentUserId: () => user);

      expect(box.get(draft.localId)!.ownerId, _a);
      user = _b;
      expect(service.getDraft('7'), isNull);
      user = _a;
      expect(service.getDraft('7'), isNotNull);
    });
  });

  group('ReportLocalDataSource', () {
    Reporte reporte(String id, {int piscina = 7}) => Reporte(
          id: 0,
          piscinaId: piscina,
          pileteroId: '',
          estado: EstadoReporte.regular,
          realizadoEn: DateTime.now(),
          clientLocalId: id,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );

    test('A guarda, entra B y no lo ve por ninguna vía; vuelve A y sí', () async {
      await local.saveReporte(reporte('local_1'), 'local_1');
      expect(box.get('local_1')!.ownerId, _a);

      user = _b;
      expect(await local.getLocalReportes(), isEmpty);
      expect(await local.getDrafts(), isEmpty);
      expect(await local.getDraftByPiscina('7'), isNull);
      expect(await local.getReporteById('local_1'), isNull);
      expect(await local.getDraftStatus('local_1'), isNull);

      user = _a;
      expect(await local.getLocalReportes(), hasLength(1));
      expect(await local.getDrafts(), hasLength(1));
      expect(await local.getDraftByPiscina('7'), isNotNull);
      expect(await local.getReporteById('local_1'), isNotNull);
    });

    test('B no puede editar, borrar ni pisar lo de A', () async {
      await local.saveReporte(reporte('local_1'), 'local_1');
      user = _b;

      await local.saveReporteItem(
        'local_1',
        ReporteItem(reporteId: 0, itemId: 5, cantidadUsada: 2),
      );
      await local.deleteReporte('local_1');
      await expectLater(
        local.updateDraftStatus('local_1', DraftStatus.complete),
        throwsStateError,
      );
      await expectLater(
        local.saveReporte(reporte('local_1'), 'local_1'),
        throwsStateError,
      );

      final kept = box.get('local_1')!;
      expect(kept.ownerId, _a);
      expect(kept.productos, isEmpty);
      expect(kept.status, isNot(DraftStatus.complete));
      expect(await local.getReporteItems('local_1'), isEmpty);
    });

    test('sin sesión no se guarda nada ni se ve nada', () async {
      await local.saveReporte(reporte('local_1'), 'local_1');
      user = null;

      expect(await local.getLocalReportes(), isEmpty);
      await expectLater(
        local.saveReporte(reporte('local_2'), 'local_2'),
        throwsStateError,
      );
      expect(box.length, 1);
    });
  });
}
