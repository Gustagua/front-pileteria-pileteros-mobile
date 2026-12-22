// test/presentation/features/pools/pools_list_exit_test.dart
//
// HU-M-08 (mobile#90): la lista de piscinas al registrar la salida con
// borradores. «Seguir con los reportes» vuelve a la lista resaltando las
// piscinas que falta terminar (si es una sola, abre esa); «Borrarlos» borra
// recién cuando el piletero confirmó y la salida quedó registrada.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/viewmodels/visita_viewmodel.dart';
import 'package:gpg/presentation/features/pools/views/pools_list_view.dart';
import 'package:gpg/presentation/features/pools/widgets/check_out_steps.dart';
import 'package:gpg/presentation/features/pools/widgets/pool_card.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import 'pools_test_support.dart';

class _MockCatalog extends Mock implements CatalogRepository {}

class _MockDrafts extends Mock implements ReportDraftService {}

final _ts = DateTime(2026, 12, 22, 9);

Piscina _piscina(int id) => Piscina(
  id: id,
  cuentaId: 'c1',
  nombre: 'Pileta $id',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

void main() {
  late _MockCatalog catalog;
  late _MockDrafts drafts;
  late FakeVisitaRepository repository;
  late VisitaViewModel visita;
  late Map<String, ReportState> states;
  late List<Piscina> opened;
  late List<int> poolIds;
  late bool? poppedWith;

  setUp(() {
    catalog = _MockCatalog();
    drafts = _MockDrafts();
    repository = FakeVisitaRepository();
    visita = activeVisitaViewModel(repository);
    opened = [];
    poppedWith = null;
    poolIds = [1, 2, 3, 4];
    states = {
      '1': ReportState.completed,
      '2': ReportState.inProgress,
      '3': ReportState.inProgress,
      '4': ReportState.notStarted,
    };
    when(() => catalog.getPiscinas()).thenAnswer(
      (_) async => Result.success([for (final id in poolIds) _piscina(id)]),
    );
    when(() => drafts.getPoolStates(any())).thenAnswer(
      (_) => {
        for (final id in poolIds) '$id': states['$id'] ?? ReportState.notStarted,
      },
    );
    when(() => drafts.clearCuentaDrafts(any())).thenAnswer((_) async {});
  });

  tearDown(() => visita.dispose());

  Future<PoolsListViewModel> open(
    WidgetTester tester, {
    double textScale = 1,
  }) async {
    // Alta: la lista arma solo lo que se ve y acá se miran todas las tarjetas.
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final vm = PoolsListViewModel(
      catalogRepository: catalog,
      draftService: drafts,
      cuentaId: 'c1',
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: GustaguaTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  poppedWith = await Navigator.of(context).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => MultiProvider(
                        providers: [
                          ChangeNotifierProvider<PoolsListViewModel>.value(
                            value: vm,
                          ),
                          ChangeNotifierProvider<VisitaViewModel>.value(
                            value: visita,
                          ),
                        ],
                        child: PoolsListView(
                          cuentaNombre: 'Hotel Sol',
                          onPiscinaSelected: opened.add,
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('entrar'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('entrar'));
    await tester.pumpAndSettle();
    return vm;
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final finder = find.text(text);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openCheckOut(WidgetTester tester) =>
      tapText(tester, 'Registrar Salida');

  int highlighted() => find.text(kPoolCardUnfinishedLabel).evaluate().length;

  group('Seguir con los reportes', () {
    testWidgets('con varios borradores resalta esas piscinas y avisa cuántos', (
      tester,
    ) async {
      await open(tester);
      expect(highlighted(), 0, reason: 'antes de salir no hay nada resaltado');

      await openCheckOut(tester);
      await tapText(tester, kCheckOutKeepWorking);

      expect(highlighted(), 2);
      expect(find.text(poolsUnfinishedBannerText(2)), findsOneWidget);
      // Las otras piscinas no se marcan y no se abrió ningún reporte.
      expect(opened, isEmpty);
      verifyNever(() => drafts.clearCuentaDrafts(any()));
      expect(repository.exits, 0);
    });

    testWidgets('con un solo borrador abre directamente ese', (tester) async {
      states['3'] = ReportState.notStarted;
      await open(tester);

      await openCheckOut(tester);
      await tapText(tester, kCheckOutKeepWorking);

      expect(opened.map((p) => p.id), [2]);
      expect(highlighted(), 0);
      verifyNever(() => drafts.clearCuentaDrafts(any()));
    });

    testWidgets('al terminar un borrador esa piscina deja de estar marcada', (
      tester,
    ) async {
      final vm = await open(tester);
      await openCheckOut(tester);
      await tapText(tester, kCheckOutKeepWorking);
      expect(highlighted(), 2);

      // El piletero termina el reporte de la 2 y la lista se refresca.
      states['2'] = ReportState.completed;
      await vm.refresh();
      await tester.pumpAndSettle();

      expect(highlighted(), 1);
      expect(find.text(poolsUnfinishedBannerText(1)), findsOneWidget);

      states['3'] = ReportState.completed;
      await vm.refresh();
      await tester.pumpAndSettle();

      expect(highlighted(), 0);
      expect(find.textContaining('terminar'), findsNothing);
    });

    testWidgets('se puede volver a salir y elegir otra vez', (tester) async {
      await open(tester);
      await openCheckOut(tester);
      await tapText(tester, kCheckOutKeepWorking);
      await openCheckOut(tester);
      await tapText(tester, kCheckOutKeepWorking);

      expect(highlighted(), 2);
      verifyNever(() => drafts.clearCuentaDrafts(any()));
    });
  });

  group('Borrarlos', () {
    testWidgets('no borra nada hasta confirmar y registrar la salida', (
      tester,
    ) async {
      await open(tester);
      await openCheckOut(tester);
      await tapText(tester, kCheckOutDeleteDrafts);

      verifyNever(() => drafts.clearCuentaDrafts(any()));

      await tapText(tester, kCheckOutDeleteConfirm);
      verifyNever(() => drafts.clearCuentaDrafts(any()));

      await tapText(tester, 'Confirmar Salida');

      verify(() => drafts.clearCuentaDrafts('c1')).called(1);
      expect(repository.exits, 1);
      expect(poppedWith, isTrue);
    });

    testWidgets('si la salida falla no se borra ningún borrador', (
      tester,
    ) async {
      repository.failNext = StateError('sin disco');
      await open(tester);
      await openCheckOut(tester);
      await tapText(tester, kCheckOutDeleteDrafts);
      await tapText(tester, kCheckOutDeleteConfirm);

      await tapText(tester, 'Confirmar Salida');

      verifyNever(() => drafts.clearCuentaDrafts(any()));
      expect(poppedWith, isNull);
    });

    testWidgets('cancelar el aviso no borra ni registra', (tester) async {
      await open(tester);
      await openCheckOut(tester);
      await tapText(tester, kCheckOutDeleteDrafts);

      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();

      verifyNever(() => drafts.clearCuentaDrafts(any()));
      expect(repository.exits, 0);
      expect(poppedWith, isNull);
    });

    testWidgets('si no se pudo borrar un borrador la salida igual se cierra', (
      tester,
    ) async {
      when(
        () => drafts.clearCuentaDrafts(any()),
      ).thenThrow(StateError('disco'));
      await open(tester);
      await openCheckOut(tester);
      await tapText(tester, kCheckOutDeleteDrafts);
      await tapText(tester, kCheckOutDeleteConfirm);

      await tapText(tester, 'Confirmar Salida');

      expect(repository.exits, 1);
      expect(poppedWith, isTrue);
    });
  });

  group('casos límite', () {
    testWidgets('dos toques seguidos en «Registrar Salida» abren un solo aviso', (
      tester,
    ) async {
      await open(tester);

      final fab = find.text('Registrar Salida');
      await tester.tap(fab);
      await tester.tap(fab, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text(kCheckOutPendingTitle), findsOneWidget);
    });

    testWidgets('Atrás abre el aviso de salida y no sale de la lista', (
      tester,
    ) async {
      await open(tester);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text(kCheckOutPendingTitle), findsOneWidget);
      expect(poppedWith, isNull);
      expect(repository.exits, 0);
    });

    testWidgets('lista larga con texto al 200 %: el aviso y las marcas no desbordan', (
      tester,
    ) async {
      poolIds = List<int>.generate(40, (i) => i + 1);
      states = {
        for (final id in poolIds)
          '$id': id.isEven ? ReportState.inProgress : ReportState.notStarted,
      };
      await open(tester, textScale: 2);
      await openCheckOut(tester);
      await tapText(tester, kCheckOutKeepWorking);

      expect(find.text(poolsUnfinishedBannerText(20)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('tarjeta resaltada', () {
    testWidgets('dice «Falta terminar este reporte» con texto, no solo color', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PoolCard(
                piscina: _piscina(2),
                state: PiscinaReportState.inProgress,
                isHighlighted: true,
              ),
            ),
          ),
        ),
      );

      expect(find.text(kPoolCardUnfinishedLabel), findsOneWidget);
      expect(find.text('Continuar reporte'), findsOneWidget);
    });

    testWidgets('sin resaltar no agrega nada', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PoolCard(
                piscina: _piscina(2),
                state: PiscinaReportState.inProgress,
              ),
            ),
          ),
        ),
      );

      expect(find.text(kPoolCardUnfinishedLabel), findsNothing);
    });
  });
}
