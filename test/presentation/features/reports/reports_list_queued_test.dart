// test/presentation/features/reports/reports_list_queued_test.dart
//
// La lista de reportes con lo que todavía no llegó, con su estado real
// (SYNC-32, M-39b, mobile#73): los reportes encolados aparecen junto con los
// del servidor, y uno que ya llegó pero tiene fotos por enviar lo dice.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/domain/repositories/report_repository.dart';
import 'package:gpg/presentation/features/reports/viewmodels/reports_list_viewmodel.dart';
import 'package:gpg/presentation/features/reports/views/reports_list_screen.dart';
import 'package:gpg/presentation/features/reports/widgets/report_card.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:sync_engine/sync_engine.dart';

import '../sync/fake_sync_engine.dart';

class _MockReports extends Mock implements ReportRepository {}

class _MockCatalog extends Mock implements CatalogRepository {}

final _ts = DateTime.utc(2026, 12, 20, 17);

Reporte _server(int id, {String? clientLocalId, int piscinaId = 7}) => Reporte(
  id: id,
  piscinaId: piscinaId,
  pileteroId: 'u1',
  estado: EstadoReporte.bueno,
  realizadoEn: _ts,
  clientLocalId: clientLocalId,
  createdAt: _ts,
  updatedAt: _ts,
  piscinaNombre: 'Pileta Norte',
  cuentaNombre: 'Hotel Sol',
);

Piscina _piscina(int id, String nombre) => Piscina(
  id: id,
  cuentaId: 'c1',
  nombre: nombre,
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

void main() {
  late _MockReports reports;
  late _MockCatalog catalog;
  late SyncRig rig;
  late SyncStatusController controller;
  late List<Reporte> serverList;
  var calls = 0;

  setUpAll(() {
    registerFallbackValue(const ReporteQueryParams());
  });

  setUp(() async {
    calls = 0;
    serverList = [];
    reports = _MockReports();
    catalog = _MockCatalog();
    rig = SyncRig();
    controller = rig.controller();
    when(() => catalog.getCuentas()).thenAnswer(
      (_) async => const Result.success(<Cuenta>[]),
    );
    when(() => catalog.getPiscinas()).thenAnswer(
      (_) async => Result.success([_piscina(7, 'Pileta Norte')]),
    );
    when(() => reports.getReportesFiltered(any())).thenAnswer((_) async {
      calls++;
      return Result.success(List.of(serverList));
    });
  });
  tearDown(() => controller.dispose());

  /// Un reporte encolado con [photos] fotos y los datos que viajan.
  Future<void> enqueue(
    String id, {
    int photos = 0,
    int piscina = 7,
    DateTime? at,
  }) async {
    final createdAt = at ?? _ts;
    await rig.store.enqueueAll([
      NewJob(
        id: id,
        type: JobType.report,
        ownerId: 'u1',
        createdAt: createdAt,
        group: id,
        payload: {
          'p_piscina_id': piscina,
          'p_estado': 'bueno',
          'p_realizado_en': createdAt.toIso8601String(),
        },
      ),
      for (var i = 1; i <= photos; i++)
        NewJob(
          id: '$id-f$i',
          type: JobType.photo,
          ownerId: 'u1',
          createdAt: createdAt,
          group: id,
          dependsOn: [id],
          payload: const {'bytes': 100},
        ),
    ]);
  }

  Future<ReportsListViewModel> build() async {
    await controller.start();
    final vm = ReportsListViewModel(
      reportRepository: reports,
      catalogRepository: catalog,
      syncStatus: controller,
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    return vm;
  }

  group('ReportsListViewModel con la cola', () {
    test('un reporte encolado aparece con su estado real', () async {
      await enqueue('r1', photos: 2);
      final vm = await build();

      final queued = vm.queuedOnly;

      expect(queued, hasLength(1));
      expect(queued.single.reporte.clientLocalId, 'r1');
      expect(queued.single.reporte.id, 0);
      expect(queued.single.group.status, SyncGroupStatus.onPhone);
      expect(queued.single.group.statusLabel, 'En el teléfono');
      vm.dispose();
    });

    test('uno que ya está en el servidor no se repite: lleva el estado', () async {
      await enqueue('r1', photos: 2);
      await rig.markDone(['r1']);
      serverList = [_server(10, clientLocalId: 'r1')];
      final vm = await build();

      expect(vm.queuedOnly, isEmpty);
      expect(vm.queuedGroupOf(serverList.single)!.statusLabel, 'Enviado, faltan 2 fotos');
      vm.dispose();
    });

    test('un reporte del servidor que ya llegó completo no lleva estado', () async {
      serverList = [_server(10, clientLocalId: 'r0')];
      final vm = await build();

      expect(vm.queuedGroupOf(serverList.single), isNull);
      expect(vm.queuedGroupOf(_server(11)), isNull);
      vm.dispose();
    });

    test('con filtros activos solo se ven los del servidor', () async {
      await enqueue('r1');
      final vm = await build();
      expect(vm.queuedOnly, hasLength(1));

      vm.addFilter(
        const FilterOption(
          id: 'estado_bueno',
          label: 'bueno',
          type: FilterType.estado,
          value: 3,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(vm.queuedOnly, isEmpty);
      vm.dispose();
    });

    test('los más nuevos van arriba', () async {
      await enqueue('r1', at: _ts);
      await enqueue('r2', at: _ts.add(const Duration(hours: 1)));
      final vm = await build();

      expect(vm.queuedOnly.map((e) => e.group.key), ['r2', 'r1']);
      vm.dispose();
    });

    test('lo que necesita atención lo dice', () async {
      await enqueue('r1', photos: 1);
      await rig.markDone(['r1']);
      await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
      serverList = [_server(10, clientLocalId: 'r1')];
      final vm = await build();

      expect(
        vm.queuedGroupOf(serverList.single)!.status,
        SyncGroupStatus.needsAttention,
      );
      vm.dispose();
    });

    test('al llegar un reporte se vuelve a leer la primera página', () async {
      await enqueue('r1');
      final vm = await build();
      final before = calls;
      serverList = [_server(10, clientLocalId: 'r1')];

      await rig.markDone(['r1']);
      await controller.refresh();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(calls, before + 1);
      expect(vm.reportes.map((r) => r.id), [10]);
      expect(vm.queuedOnly, isEmpty);
      vm.dispose();
    });

    test('sin estado de la cola la lista es solo la del servidor', () async {
      final vm = ReportsListViewModel(
        reportRepository: reports,
        catalogRepository: catalog,
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(vm.queuedOnly, isEmpty);
      expect(vm.queuedGroupOf(_server(1, clientLocalId: 'x')), isNull);
      vm.dispose();
    });

    test('cerrar la pantalla deja de escuchar la cola', () async {
      final vm = await build();
      vm.dispose();

      // No lanza: nadie avisa a un ViewModel cerrado.
      await enqueue('r9');
      await controller.refresh();
    });
  });

  group('ReportsListView con la cola', () {
    Future<void> pump(
      WidgetTester tester, {
      double textScale = 1.0,
      List<BuildContext>? opened,
      List<Reporte>? detailOpened,
    }) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(360, 800),
              textScaler: TextScaler.linear(textScale),
            ),
            child: ChangeNotifierProvider(
              create: (_) => ReportsListViewModel(
                reportRepository: reports,
                catalogRepository: catalog,
                syncStatus: controller,
              ),
              child: ReportsListScreen(
                openSync: (context) => opened?.add(context),
                openSettings: (_) {},
                openDetail: (_, reporte) => detailOpened?.add(reporte),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('el reporte encolado se ve arriba, con su estado y sin número', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await enqueue('r1', photos: 2);
        await controller.start();
      });
      serverList = [_server(10, clientLocalId: 'r0')];

      await pump(tester);

      expect(find.text('En el teléfono'), findsOneWidget);
      expect(find.text('#10'), findsOneWidget);
      // El del teléfono va antes que el del servidor.
      final queuedTop = tester.getTopLeft(find.text('En el teléfono')).dy;
      final serverTop = tester.getTopLeft(find.text('#10')).dy;
      expect(queuedTop, lessThan(serverTop));
      expect(find.text('Pendiente'), findsNothing);
      expect(find.text('Subiendo'), findsNothing);
    });

    testWidgets('tocar un reporte encolado abre «Sincronización»', (tester) async {
      await tester.runAsync(() async {
        await enqueue('r1');
        await controller.start();
      });
      final opened = <BuildContext>[];

      await pump(tester, opened: opened);
      await tester.tap(find.text('En el teléfono'));
      await tester.pump();

      expect(opened, hasLength(1));
    });

    testWidgets('sin conexión los pendientes se ven igual, con el aviso debajo', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await enqueue('r1');
        await controller.start();
      });
      when(() => reports.getReportesFiltered(any())).thenAnswer(
        (_) async => const Result.failure(NetworkFailure(message: 'sin red')),
      );

      await pump(tester);

      expect(find.text('En el teléfono'), findsOneWidget);
      expect(
        find.text('Esta funcionalidad requiere conexión a internet'),
        findsOneWidget,
      );
    });

    testWidgets('un reporte que llegó con fotos por enviar lo dice', (tester) async {
      await tester.runAsync(() async {
        await enqueue('r1', photos: 2);
        await rig.markDone(['r1']);
        await controller.start();
      });
      serverList = [_server(10, clientLocalId: 'r1')];

      await pump(tester);

      expect(find.text('#10'), findsOneWidget);
      expect(find.text('Enviado, faltan 2 fotos'), findsOneWidget);
    });

    testWidgets('con una lista larga se recorre entera sin errores', (tester) async {
      await tester.runAsync(() async {
        for (var i = 0; i < 12; i++) {
          await enqueue('r$i', photos: 1, at: _ts.add(Duration(minutes: i)));
        }
        await controller.start();
      });
      serverList = [for (var i = 0; i < 5; i++) _server(100 + i)];

      await pump(tester);
      await tester.scrollUntilVisible(
        find.text('#100'),
        500,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 100,
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('#100'), findsOneWidget);
    });

    testWidgets('sin nada pendiente ni del servidor dice que no hay reportes', (
      tester,
    ) async {
      await tester.runAsync(() => controller.start());

      await pump(tester);

      expect(find.text('No hay reportes'), findsOneWidget);
    });
  });

  group('ReportCard', () {
    testWidgets('con texto al 200 % y un estado largo no hay desbordes', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await enqueue('r1', photos: 12);
        await rig.markDone(['r1']);
        await controller.start();
      });
      final group = controller.overview!.groups.single;
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(2.0),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: ReportCard(
                  reporte: _server(10, clientLocalId: 'r1'),
                  hotelNombre: 'Hotel Gran Palacio de las Termas y Spa',
                  piscinaNombre: 'Piscina climatizada exterior número uno',
                  syncGroup: group,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Enviado, faltan 12 fotos'), findsOneWidget);
    });

    testWidgets('un reporte que necesita atención va con ícono y texto', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await enqueue('r1', photos: 1);
        await rig.markDone(['r1']);
        await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
        await controller.start();
      });
      final group = controller.overview!.groups.single;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportCard(
              reporte: _server(10, clientLocalId: 'r1'),
              hotelNombre: 'Hotel Sol',
              piscinaNombre: 'Pileta Norte',
              syncGroup: group,
              onTap: () {},
            ),
          ),
        ),
      );

      expect(find.text('Necesita atención'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
    });
  });
}
