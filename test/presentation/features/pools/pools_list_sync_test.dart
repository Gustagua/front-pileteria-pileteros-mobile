// test/presentation/features/pools/pools_list_sync_test.dart
//
// La lista de piletas con el estado real del reporte de hoy (SYNC-32, M-39b,
// mobile#73).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/widgets/pool_card.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sync_engine/sync_engine.dart';

import '../sync/fake_sync_engine.dart';

class _MockCatalog extends Mock implements CatalogRepository {}

class _MockDrafts extends Mock implements ReportDraftService {}

final _today = DateTime(2026, 12, 21, 12);

Piscina _piscina(int id) => Piscina(
  id: id,
  cuentaId: 'c1',
  nombre: 'Pileta $id',
  activo: true,
  createdAt: _today,
  updatedAt: _today,
);

void main() {
  late _MockCatalog catalog;
  late _MockDrafts drafts;
  late SyncRig rig;
  late SyncStatusController controller;

  setUp(() async {
    catalog = _MockCatalog();
    drafts = _MockDrafts();
    rig = SyncRig();
    controller = rig.controller();
    when(() => catalog.getPiscinas()).thenAnswer(
      (_) async => Result.success([_piscina(7), _piscina(8)]),
    );
    when(() => drafts.getPoolStates(any())).thenReturn({
      '7': ReportState.completed,
      '8': ReportState.notStarted,
    });
  });
  tearDown(() => controller.dispose());

  Future<void> enqueue(String id, {required int piscina, DateTime? at}) =>
      rig.store.enqueue(
        NewJob(
          id: id,
          type: JobType.report,
          ownerId: 'u1',
          // La hora en UTC: el reporte de «hoy» se mide en hora local.
          createdAt: (at ?? _today).toUtc(),
          group: id,
          payload: {'p_piscina_id': piscina},
        ),
      );

  Future<PoolsListViewModel> build() async {
    await controller.start();
    final vm = PoolsListViewModel(
      catalogRepository: catalog,
      draftService: drafts,
      cuentaId: 'c1',
      syncStatus: controller,
      now: () => _today,
    );
    await Future<void>.delayed(Duration.zero);
    return vm;
  }

  test('la pileta con un reporte de hoy en la cola dice su estado real', () async {
    await enqueue('r1', piscina: 7);
    final vm = await build();

    expect(vm.syncGroupOfToday('7')!.statusLabel, 'En el teléfono');
    expect(vm.syncGroupOfToday('8'), isNull);
    vm.dispose();
  });

  test('un reporte de otro día no cuenta', () async {
    await enqueue('r1', piscina: 7, at: _today.subtract(const Duration(days: 1)));
    final vm = await build();

    expect(vm.syncGroupOfToday('7'), isNull);
    vm.dispose();
  });

  test('con dos reportes de hoy toma el más nuevo', () async {
    await enqueue('r1', piscina: 7);
    await enqueue('r2', piscina: 7);
    await rig.markDone(['r1']);
    final vm = await build();

    // r1 ya está hecho y no figura; queda r2.
    expect(vm.syncGroupOfToday('7')!.key, 'r2');
    vm.dispose();
  });

  test('un id que no es un número no rompe', () async {
    final vm = await build();

    expect(vm.syncGroupOfToday('x'), isNull);
    vm.dispose();
  });

  test('cuando la cola cambia, la lista se vuelve a pintar', () async {
    final vm = await build();
    var notified = 0;
    vm.addListener(() => notified++);
    final before = notified;

    await enqueue('r1', piscina: 7);
    await controller.refresh();

    expect(notified, greaterThan(before));
    expect(vm.syncGroupOfToday('7'), isNotNull);
    vm.dispose();
  });

  test('sin estado de la cola no hay estado por pileta', () async {
    final vm = PoolsListViewModel(
      catalogRepository: catalog,
      draftService: drafts,
      cuentaId: 'c1',
    );
    await Future<void>.delayed(Duration.zero);

    expect(vm.syncGroupOfToday('7'), isNull);
    vm.dispose();
  });

  group('PoolCard', () {
    Future<void> pump(WidgetTester tester, {SyncGroup? group}) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PoolCard(
                piscina: _piscina(7),
                state: PiscinaReportState.completed,
                syncGroup: group,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('con el reporte en la cola muestra su estado', (tester) async {
      await tester.runAsync(() async {
        await enqueue('r1', piscina: 7);
        await controller.start();
      });

      await pump(tester, group: controller.overview!.groups.single);

      expect(find.text('En el teléfono'), findsOneWidget);
      expect(find.text('Reporte completado'), findsOneWidget);
    });

    testWidgets('sin la cola queda solo «Reporte completado»', (tester) async {
      await pump(tester);

      expect(find.text('En el teléfono'), findsNothing);
      expect(find.text('Reporte completado'), findsOneWidget);
    });
  });
}
