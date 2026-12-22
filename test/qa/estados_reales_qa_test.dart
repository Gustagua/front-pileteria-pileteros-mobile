// QA #73 (SYNC-32, M-39b): el estado real de cada reporte encolado en las
// listas, el indicador global y el aviso de cierre de sesión, vistos por una
// persona. Textos literales del informe §5.10 (los fija el criterio «Un reporte
// encolado aparece en el listado con su estado»), estados, accesibilidad,
// tamaños y casos límite. Sin diseño versionado: la cobertura es por pantalla.
//
// Con `--dart-define=QA_CAPTURAS=<carpeta>` guarda una captura PNG de cada
// estado (fuera del repo).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/domain/repositories/report_repository.dart';
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/widgets/pool_card.dart';
import 'package:gpg/presentation/features/reports/viewmodels/reports_list_viewmodel.dart';
import 'package:gpg/presentation/features/reports/views/reports_list_screen.dart';
import 'package:gpg/presentation/features/reports/widgets/report_card.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gpg/application/usecases/auth/request_sign_out_use_case.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/presentation/features/settings/widgets/sign_out_dialogs.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:sync_engine/sync_engine.dart';

import '../presentation/features/sync/fake_sync_engine.dart';

class _MockReports extends Mock implements ReportRepository {}

class _MockCatalog extends Mock implements CatalogRepository {}

class _MockDrafts extends Mock implements ReportDraftService {}

final _ts = DateTime.utc(2026, 12, 20, 17);

const _capturas = String.fromEnvironment('QA_CAPTURAS');
final _raiz = GlobalKey();

/// Roboto del SDK: sin ella el test usa Ahem y el texto ocupa casi el doble.
Future<void> _cargarFuentes() async {
  const dir = '/sdks/flutter/bin/cache/artifacts/material_fonts';
  if (!Directory(dir).existsSync()) return;
  Future<ByteData> leer(String f) async =>
      ByteData.sublistView(await File('$dir/$f').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final f in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(leer('Roboto-$f.ttf'));
  }
  await roboto.load();
  final iconos = FontLoader('MaterialIcons')
    ..addFont(leer('MaterialIcons-Regular.otf'));
  await iconos.load();
}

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

  setUpAll(() async {
    registerFallbackValue(const ReporteQueryParams());
    await _cargarFuentes();
  });

  setUp(() {
    serverList = [];
    reports = _MockReports();
    catalog = _MockCatalog();
    rig = SyncRig();
    controller = rig.controller();
    when(
      () => catalog.getCuentas(),
    ).thenAnswer((_) async => const Result.success(<Cuenta>[]));
    when(
      () => catalog.getPiscinas(),
    ).thenAnswer((_) async => Result.success([_piscina(7, 'Pileta Norte')]));
    when(
      () => reports.getReportesFiltered(any()),
    ).thenAnswer((_) async => Result.success(List.of(serverList)));
  });
  tearDown(() => controller.dispose());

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

  /// Los cuatro estados de la lista a la vez: dos solo en el teléfono («En el
  /// teléfono» y «Enviando») y dos que ya llegaron al servidor («Enviado,
  /// faltan 2 fotos» y «Necesita atención»).
  Future<void> cuatroEstados(WidgetTester tester) async {
    await tester.runAsync(() async {
      await enqueue('r-inv', photos: 1, at: _ts);
      await rig.markDone(['r-inv']);
      await rig.makeInvalid('r-inv-f1', 'tipo_no_permitido');
      await enqueue(
        'r-falta',
        photos: 2,
        at: _ts.add(const Duration(hours: 1)),
      );
      await rig.markDone(['r-falta']);
      await enqueue('r-tel', photos: 2, at: _ts.add(const Duration(hours: 2)));
      await enqueue('r-env', photos: 2, at: _ts.add(const Duration(hours: 3)));
      rig.publish(
        const SyncProgress(
          phase: SyncPhase.syncing,
          pendingJobs: 3,
          pendingBytes: 300,
          active: ActiveTransfer(
            jobId: 'r-env',
            type: JobType.report,
            group: 'r-env',
            sentBytes: 10,
            totalBytes: 100,
          ),
        ),
      );
      await controller.start();
    });
    serverList = [
      _server(10, clientLocalId: 'r-falta'),
      _server(11, clientLocalId: 'r-inv'),
    ];
  }

  Future<void> capturar(WidgetTester tester, String nombre) async {
    if (_capturas.isEmpty) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_raiz),
    );
    final image = await tester.runAsync(() => boundary.toImage());
    final bytes = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.png),
    );
    Directory(_capturas).createSync(recursive: true);
    File(
      '$_capturas/$nombre.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  }

  Future<void> envolver(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(360, 800),
    ThemeData? theme,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _raiz,
        child: MaterialApp(
          theme: theme ?? GustaguaTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> bombearLista(
    WidgetTester tester, {
    Size size = const Size(360, 800),
    ThemeData? theme,
    double textScale = 1,
    List<int>? opened,
  }) => envolver(
    tester,
    ChangeNotifierProvider(
      create: (_) => ReportsListViewModel(
        reportRepository: reports,
        catalogRepository: catalog,
        syncStatus: controller,
      ),
      child: ReportsListScreen(
        openSync: (_) => opened?.add(1),
        openSettings: (_) {},
        openDetail: (_, _) {},
      ),
    ),
    size: size,
    theme: theme,
    textScale: textScale,
  );

  group('Lista de reportes: textos literales del informe §5.10', () {
    testWidgets('los cuatro estados se ven con su texto', (tester) async {
      await cuatroEstados(tester);
      await bombearLista(tester);

      expect(find.text('En el teléfono'), findsOneWidget);
      expect(find.text('Enviando'), findsOneWidget);
      expect(find.text('Enviado, faltan 2 fotos'), findsOneWidget);
      expect(find.text('Necesita atención'), findsOneWidget);
      // Los que ya llegaron conservan su número; los del teléfono no tienen.
      expect(find.text('#10'), findsOneWidget);
      expect(find.text('#11'), findsOneWidget);
      expect(find.textContaining('#0'), findsNothing);
      expect(tester.takeException(), isNull);
      await capturar(tester, 'reportes-cuatro-estados-360-claro');
    });

    testWidgets('tema oscuro: los cuatro estados se ven sin errores', (
      tester,
    ) async {
      await cuatroEstados(tester);
      await bombearLista(tester, theme: GustaguaTheme.dark);

      expect(find.text('Necesita atención'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capturar(tester, 'reportes-cuatro-estados-360-oscuro');
    });

    testWidgets('el reporte que llegó completo no lleva una fila de estado', (
      tester,
    ) async {
      await tester.runAsync(() => controller.start());
      serverList = [_server(10, clientLocalId: 'r0')];
      await bombearLista(tester);

      expect(find.text('#10'), findsOneWidget);
      expect(find.textContaining('Enviado'), findsNothing);
      expect(find.textContaining('En el teléfono'), findsNothing);
    });
  });

  group('Lista de reportes: accesibilidad', () {
    for (final entrada in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets('toque, etiquetas y contraste (${entrada.key})', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await cuatroEstados(tester);
        await bombearLista(tester, theme: entrada.value);

        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        // La barra «Fecha»/«Filtros» ya medía 36 px antes de este PR; acá se
        // miden las tarjetas con el estado real.
        for (final card in find.byType(ReportCard).evaluate()) {
          final size = tester.getSize(find.byWidget(card.widget));
          expect(size.height, greaterThanOrEqualTo(48));
          expect(size.width, greaterThanOrEqualTo(48));
        }
        handle.dispose();
      });
    }

    testWidgets('el estado se anuncia con su texto (no solo con el color)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await cuatroEstados(tester);
      await bombearLista(tester);

      expect(
        find.bySemanticsLabel('Estado del envío: Necesita atención'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Estado del envío: En el teléfono'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      handle.dispose();
    });
  });

  group('Lista de reportes: tamaños', () {
    testWidgets('320 px y texto al 200 % con la cola: sin desbordes', (
      tester,
    ) async {
      await cuatroEstados(tester);
      await bombearLista(tester, size: const Size(320, 568), textScale: 2);

      expect(tester.takeException(), isNull);
      await capturar(tester, 'reportes-cuatro-estados-320-200');
    });

    testWidgets(
      'QA #73: sin conexión con pendientes y texto al 200 %, el aviso de abajo '
      'no desborda',
      (tester) async {
        await tester.runAsync(() async {
          await enqueue('r1', photos: 1);
          await controller.start();
        });
        when(() => reports.getReportesFiltered(any())).thenAnswer(
          (_) async => const Result.failure(NetworkFailure(message: 'sin red')),
        );
        await bombearLista(tester, size: const Size(360, 640), textScale: 2);

        await capturar(tester, 'reportes-sin-conexion-con-cola-200');
        expect(find.text('En el teléfono'), findsOneWidget);
        expect(find.text('Reintentar'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      // QA #73: el aviso de abajo mide 300 px fijos y desborda a texto al 200 %.
      skip: true,
    );

    testWidgets(
      'QA #73: con un error del servidor y pendientes a texto al 200 %, el '
      'aviso de abajo no desborda',
      (tester) async {
        await tester.runAsync(() async {
          await enqueue('r1', photos: 1);
          await controller.start();
        });
        when(() => reports.getReportesFiltered(any())).thenAnswer(
          (_) async => const Result.failure(
            ServerFailure(
              message: 'No pudimos cargar los reportes. Probá de nuevo.',
            ),
          ),
        );
        await bombearLista(tester, textScale: 2);

        await capturar(tester, 'reportes-error-con-cola-200');
        expect(find.text('En el teléfono'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      // QA #73: el aviso de abajo mide 300 px fijos y desborda a texto al 200 %.
      skip: true,
    );

    testWidgets('sin conexión con pendientes a tamaño normal: se ve completo', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await enqueue('r1', photos: 1);
        await controller.start();
      });
      when(() => reports.getReportesFiltered(any())).thenAnswer(
        (_) async => const Result.failure(NetworkFailure(message: 'sin red')),
      );
      await bombearLista(tester);

      expect(find.text('En el teléfono'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capturar(tester, 'reportes-sin-conexion-con-cola-360');
    });
  });

  group('Lista de reportes: casos límite', () {
    testWidgets('solo pendientes, sin nada del servidor: se ven y se abren', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await enqueue('r1');
        await controller.start();
      });
      final opened = <int>[];
      await bombearLista(tester, opened: opened);

      expect(find.text('No hay reportes'), findsNothing);
      await tester.tap(find.text('En el teléfono'));
      await tester.pump();
      expect(opened, hasLength(1));
    });

    testWidgets('con filtros activos los pendientes no se mezclan', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await enqueue('r1');
        await controller.start();
      });
      await bombearLista(tester);
      final vm = tester
          .element(find.byType(ReportsListScreen))
          .read<ReportsListViewModel>();
      vm.addFilter(
        const FilterOption(
          id: 'estado_bueno',
          label: 'bueno',
          type: FilterType.estado,
          value: 3,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('En el teléfono'), findsNothing);
    });

    test(
      'QA #73: un reporte que llegó se sigue viendo aunque no se pueda releer '
      'la primera página',
      () async {
        await enqueue('r1');
        await controller.start();
        final vm = ReportsListViewModel(
          reportRepository: reports,
          catalogRepository: catalog,
          syncStatus: controller,
        );
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(vm.queuedOnly, hasLength(1));

        // Llega: sale de la cola, pero la relectura del servidor falla.
        when(() => reports.getReportesFiltered(any())).thenAnswer(
          (_) async => const Result.failure(NetworkFailure(message: 'sin red')),
        );
        await rig.markDone(['r1']);
        await controller.refresh();
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        // El reporte no puede quedar en ningún lado: ni arriba como pendiente
        // ni en la lista del servidor.
        expect(vm.queuedOnly.length + vm.reportes.length, greaterThan(0));
        vm.dispose();
      },
      skip:
          'QA #73: al llegar un reporte, si la relectura de la primera página '
          'falla, el reporte desaparece de la lista hasta el próximo refresco',
    );

    test(
      'QA #73: un reporte que llegó se ve también si el piletero ya recorrió '
      'más de una página',
      () async {
        await enqueue('r1');
        await controller.start();
        serverList = [for (var i = 0; i < 20; i++) _server(100 + i)];
        final vm = ReportsListViewModel(
          reportRepository: reports,
          catalogRepository: catalog,
          syncStatus: controller,
        );
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        await vm.loadMore();
        expect(vm.reportes.length, greaterThan(20));

        serverList = [
          _server(10, clientLocalId: 'r1'),
          for (var i = 0; i < 19; i++) _server(100 + i),
        ];
        await rig.markDone(['r1']);
        await controller.refresh();
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final visible =
            vm.queuedOnly.length +
            vm.reportes.where((r) => r.clientLocalId == 'r1').length;
        expect(visible, greaterThan(0));
        vm.dispose();
      },
      skip:
          'QA #73: con más de 20 reportes cargados, el reporte que llega sale '
          'de la cola y no aparece en la lista hasta recargarla a mano',
    );
  });

  group('Lista de piletas: estado real del reporte de hoy', () {
    final hoyTarde = DateTime(2026, 12, 21, 23, 30);
    late _MockDrafts drafts;

    setUp(() {
      drafts = _MockDrafts();
      when(
        () => drafts.getPoolStates(any()),
      ).thenReturn({'7': ReportState.completed, '8': ReportState.notStarted});
    });

    test('un reporte de las 23:30 hora local cuenta como de hoy', () async {
      await rig.store.enqueue(
        NewJob(
          id: 'r1',
          type: JobType.report,
          ownerId: 'u1',
          createdAt: hoyTarde.toUtc(),
          group: 'r1',
          payload: const {'p_piscina_id': 7},
        ),
      );
      await controller.start();
      final vm = PoolsListViewModel(
        catalogRepository: catalog,
        draftService: drafts,
        cuentaId: 'c1',
        syncStatus: controller,
        now: () => DateTime(2026, 12, 21, 23, 45),
      );
      await Future<void>.delayed(Duration.zero);

      expect(vm.syncGroupOfToday('7')?.statusLabel, 'En el teléfono');
      vm.dispose();
    });

    for (final entrada in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets(
        'la tarjeta con «Necesita atención» a 200 % (${entrada.key})',
        (tester) async {
          final handle = tester.ensureSemantics();
          await tester.runAsync(() async {
            await enqueue('r1', photos: 1);
            await rig.markDone(['r1']);
            await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
            await controller.start();
          });
          await envolver(
            tester,
            Scaffold(
              body: SingleChildScrollView(
                child: PoolCard(
                  piscina: Piscina(
                    id: 7,
                    cuentaId: 'c1',
                    nombre: 'Piscina climatizada exterior número uno del hotel',
                    ubicacion: 'Terraza norte, planta alta, sector familias',
                    litros: 120000,
                    activo: true,
                    createdAt: _ts,
                    updatedAt: _ts,
                  ),
                  state: PiscinaReportState.completed,
                  syncGroup: controller.overview!.groups.single,
                  onTap: () {},
                ),
              ),
            ),
            size: const Size(360, 800),
            theme: entrada.value,
            textScale: 2,
          );

          await capturar(
            tester,
            'pileta-necesita-atencion-360-200-${entrada.key}',
          );
          expect(find.text('Necesita atención'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          handle.dispose();
        },
      );
    }
  });

  group('Indicador global en Home', () {
    for (final entrada in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets('con atención, a 200 % y 320 px (${entrada.key})', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await tester.runAsync(() async {
          await enqueue('r1', photos: 1);
          await rig.markDone(['r1']);
          await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
          await controller.start();
        });
        var taps = 0;
        await envolver(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  SyncIndicatorSlot(
                    resolve: () => controller,
                    onTap: () => taps++,
                  ),
                ],
              ),
            ),
          ),
          size: const Size(320, 568),
          theme: entrada.value,
          textScale: 2,
        );

        expect(find.text('Necesita atención'), findsWidgets);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await tester.tap(find.byType(SyncIndicatorBar));
        expect(taps, 1);
        await capturar(tester, 'indicador-atencion-320-200-${entrada.key}');
        handle.dispose();
      });
    }
  });

  group('Aviso de cierre de sesión: «Ver lo pendiente»', () {
    Future<void> abrirAviso(
      WidgetTester tester, {
      required List<int> verPendiente,
      Size size = const Size(320, 568),
      double textScale = 2,
      ThemeData? theme,
    }) async {
      await envolver(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => runSignOutFlow(
                  context,
                  check: () async => const SignOutBlockedByPending(
                    PendingUploads(reports: 2, photos: 5, needAttention: 1),
                  ),
                  signOut: () async => null,
                  onSeePending: () => verPendiente.add(1),
                ),
                child: const Text('Cerrar sesión'),
              ),
            ),
          ),
        ),
        size: size,
        theme: theme,
        textScale: textScale,
      );
      await tester.tap(find.text('Cerrar sesión'));
      await tester.pumpAndSettle();
    }

    for (final entrada in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets('a 200 % y 320 px, con dos botones (${entrada.key})', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final ver = <int>[];
        await abrirAviso(tester, verPendiente: ver, theme: entrada.value);

        expect(find.text('Ver lo pendiente'), findsOneWidget);
        expect(find.text('Entendido'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await capturar(tester, 'aviso-cierre-320-200-${entrada.key}');
        handle.dispose();
      });
    }

    testWidgets(
      '«Entendido» no abre «Sincronización»; «Ver lo pendiente» sí, una vez',
      (tester) async {
        final ver = <int>[];
        await abrirAviso(
          tester,
          verPendiente: ver,
          size: const Size(360, 800),
          textScale: 1,
        );
        await tester.tap(find.text('Entendido'));
        await tester.pumpAndSettle();
        expect(ver, isEmpty);

        await tester.tap(find.text('Cerrar sesión'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ver lo pendiente'));
        await tester.pumpAndSettle();
        expect(ver, hasLength(1));
        expect(find.text('Ver lo pendiente'), findsNothing);
      },
    );
  });
}
