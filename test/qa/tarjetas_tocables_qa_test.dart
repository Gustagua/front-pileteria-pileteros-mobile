// QA #118 (seguimiento del QA de #73): las tarjetas de reportes que solo están
// en el teléfono se ven tocables («Ver envío» con flecha, colores normales) y
// la pileta no dice «Reporte completado» si su reporte necesita atención.
// Se ven en las pantallas reales (lista de reportes) y con las guías de
// accesibilidad de Flutter, en tema claro y oscuro, a 360 px y a 320 px con el
// texto al 200 %. Sin diseño versionado: la cobertura es por pantalla.
//
// Con `--dart-define=QA_CAPTURAS=<carpeta>` guarda una captura PNG de cada
// estado (fuera del repo).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/domain/repositories/report_repository.dart';
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/widgets/pool_card.dart';
import 'package:gpg/presentation/features/reports/viewmodels/reports_list_viewmodel.dart';
import 'package:gpg/presentation/features/reports/views/reports_list_screen.dart';
import 'package:gpg/presentation/features/reports/widgets/report_card.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:sync_engine/sync_engine.dart';

import '../presentation/features/sync/fake_sync_engine.dart';

class _MockReports extends Mock implements ReportRepository {}

class _MockCatalog extends Mock implements CatalogRepository {}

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

Reporte _server(int id, {String? clientLocalId}) => Reporte(
  id: id,
  piscinaId: 7,
  pileteroId: 'u1',
  estado: EstadoReporte.bueno,
  realizadoEn: _ts,
  clientLocalId: clientLocalId,
  createdAt: _ts,
  updatedAt: _ts,
  piscinaNombre: 'Pileta Norte',
  cuentaNombre: 'Hotel Sol',
);

Piscina _piscina([String nombre = 'Pileta Norte']) => Piscina(
  id: 7,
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
    ).thenAnswer((_) async => Result.success([_piscina()]));
    when(
      () => reports.getReportesFiltered(any()),
    ).thenAnswer((_) async => Result.success(List.of(serverList)));
  });
  tearDown(() => controller.dispose());

  Future<void> enqueue(String id, {int photos = 0, DateTime? at}) async {
    final createdAt = at ?? _ts;
    await rig.store.enqueueAll([
      NewJob(
        id: id,
        type: JobType.report,
        ownerId: 'u1',
        createdAt: createdAt,
        group: id,
        payload: {
          'p_piscina_id': 7,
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

  /// Dos reportes solo en el teléfono («En el teléfono» y «Enviando») y dos que
  /// ya llegaron al servidor («Enviado, faltan 2 fotos» y «Necesita atención»).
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

  Future<SyncGroup> grupoConAtencion(WidgetTester tester) async {
    await tester.runAsync(() async {
      await enqueue('r1', photos: 1);
      await rig.markDone(['r1']);
      await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
      await controller.start();
    });
    return controller.overview!.groups.single;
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

  final variantes = {
    'claro-360': (GustaguaTheme.light, const Size(360, 800), 1.0),
    'oscuro-360': (GustaguaTheme.dark, const Size(360, 800), 1.0),
    'claro-320-200': (GustaguaTheme.light, const Size(320, 640), 2.0),
    'oscuro-320-200': (GustaguaTheme.dark, const Size(320, 640), 2.0),
  };

  group('Lista de reportes: tarjetas tocables', () {
    testWidgets('«Ver envío» solo en los reportes que están en el teléfono', (
      tester,
    ) async {
      await cuatroEstados(tester);
      await bombearLista(tester);

      // Dos están solo en el teléfono («En el teléfono», «Enviando»); los dos
      // que ya llegaron al servidor abren su detalle y no llevan la pista.
      expect(find.text('Ver envío'), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(ReportCard),
          matching: find.byIcon(Icons.arrow_forward),
        ),
        findsNWidgets(2),
      );
      for (final texto in ['En el teléfono', 'Enviando']) {
        final tarjeta = find.ancestor(
          of: find.text(texto),
          matching: find.byType(ReportCard),
        );
        expect(
          find.descendant(of: tarjeta, matching: find.text('Ver envío')),
          findsOneWidget,
          reason: 'la tarjeta «$texto» dice que abre el envío',
        );
      }
      for (final texto in ['Enviado, faltan 2 fotos', 'Necesita atención']) {
        final tarjeta = find.ancestor(
          of: find.text(texto),
          matching: find.byType(ReportCard),
        );
        expect(
          find.descendant(of: tarjeta, matching: find.text('Ver envío')),
          findsNothing,
          reason: 'la tarjeta «$texto» ya tiene su detalle',
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('tocar «Ver envío» abre «Sincronización»; tocar el resto no', (
      tester,
    ) async {
      await cuatroEstados(tester);
      final opened = <int>[];
      await bombearLista(tester, opened: opened);

      await tester.tap(find.text('Ver envío').first);
      await tester.pump();
      expect(opened, hasLength(1));

      // Dos toques seguidos sobre la otra tarjeta del teléfono: cada uno abre.
      await tester.tap(find.text('Ver envío').last);
      await tester.pump();
      expect(opened, hasLength(2));
      expect(tester.takeException(), isNull);
    });

    for (final v in variantes.entries) {
      testWidgets('accesibilidad y tamaños (${v.key})', (tester) async {
        final handle = tester.ensureSemantics();
        await cuatroEstados(tester);
        await bombearLista(
          tester,
          theme: v.value.$1,
          size: v.value.$2,
          textScale: v.value.$3,
        );

        await capturar(tester, 'reportes-tocables-${v.key}');
        expect(tester.takeException(), isNull);
        expect(find.text('Ver envío'), findsWidgets);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }

    testWidgets(
      'el nombre accesible de cada tarjeta del teléfono dice qué abre',
      (tester) async {
        final handle = tester.ensureSemantics();
        await cuatroEstados(tester);
        await bombearLista(tester);

        for (final texto in ['En el teléfono', 'Enviando']) {
          final tarjeta = find.ancestor(
            of: find.text(texto),
            matching: find.byType(InkWell),
          );
          final data = tester.getSemantics(tarjeta.first).getSemanticsData();
          expect(data.label, contains('Ver envío'));
          expect(
            find.bySemanticsLabel('Estado del envío: $texto'),
            findsOneWidget,
          );
          expect(data.hasAction(SemanticsAction.tap), isTrue);
        }
        handle.dispose();
      },
    );
  });

  group('ReportCard: casos límite', () {
    Widget tarjeta({
      required bool queued,
      SyncGroup? group,
      required VoidCallback onTap,
    }) => ReportCard(
      reporte: Reporte(
        id: 0,
        piscinaId: 7,
        pileteroId: 'u1',
        estado: EstadoReporte.bueno,
        realizadoEn: _ts,
        clientLocalId: 'r1',
        createdAt: _ts,
        updatedAt: _ts,
      ),
      hotelNombre: 'Hotel Sol',
      piscinaNombre: 'Pileta Norte',
      syncGroup: group,
      isQueued: queued,
      onTap: onTap,
    );

    testWidgets(
      'en el teléfono pero sin estado de cola: «Ver envío» y tocable',
      (tester) async {
        // La lista puede mostrar la tarjeta un instante antes de que la cola
        // publique su estado: no debe romperse ni quedar sin pista.
        var taps = 0;
        await envolver(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: tarjeta(queued: true, onTap: () => taps++),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Ver envío'), findsOneWidget);
        await tester.tap(find.text('Ver envío'));
        expect(taps, 1);
      },
    );

    testWidgets(
      'un reporte del servidor se toca y no lleva la pista de envío',
      (tester) async {
        var taps = 0;
        await envolver(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: tarjeta(queued: false, onTap: () => taps++),
            ),
          ),
        );
        expect(find.text('Ver envío'), findsNothing);
        await tester.tap(find.text('Hotel Sol - Pileta Norte'));
        expect(taps, 1);
      },
    );

    testWidgets('cuando el reporte llega al servidor la pista desaparece', (
      tester,
    ) async {
      final g = await grupoConAtencion(tester);
      await envolver(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: tarjeta(queued: true, group: g, onTap: () {}),
          ),
        ),
      );
      expect(find.text('Ver envío'), findsOneWidget);
      await envolver(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: tarjeta(queued: false, group: g, onTap: () {}),
          ),
        ),
      );
      expect(find.text('Ver envío'), findsNothing);
      expect(find.text('Necesita atención'), findsOneWidget);
    });
  });

  group('PoolCard completada con «Necesita atención»', () {
    for (final v in variantes.entries) {
      testWidgets('accesibilidad y tamaños (${v.key})', (tester) async {
        final handle = tester.ensureSemantics();
        final g = await grupoConAtencion(tester);
        await envolver(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: PoolCard(
                piscina: Piscina(
                  id: 7,
                  cuentaId: 'c1',
                  nombre: 'Piscina climatizada exterior número uno',
                  ubicacion: 'Terraza norte, planta alta',
                  litros: 120000,
                  activo: true,
                  createdAt: _ts,
                  updatedAt: _ts,
                ),
                state: PiscinaReportState.completed,
                syncGroup: g,
                onTap: () {},
              ),
            ),
          ),
          theme: v.value.$1,
          size: v.value.$2,
          textScale: v.value.$3,
        );

        await capturar(tester, 'pileta-atencion-${v.key}');
        expect(tester.takeException(), isNull);
        expect(find.text('Reporte completado'), findsNothing);
        expect(find.byIcon(Icons.check_circle), findsNothing);
        expect(find.text('Necesita atención'), findsOneWidget);
        // El nombre accesible tampoco dice «completado».
        final data = tester
            .getSemantics(find.byType(InkWell).first)
            .getSemanticsData();
        expect(data.label.toLowerCase(), isNot(contains('completado')));
        expect(
          find.bySemanticsLabel('Estado del envío: Necesita atención'),
          findsOneWidget,
        );
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }

    testWidgets(
      'al pasar de «Necesita atención» a otro estado vuelve «completado»',
      (tester) async {
        final g = await grupoConAtencion(tester);
        Widget card(SyncGroup? group) => Scaffold(
          body: SingleChildScrollView(
            child: PoolCard(
              piscina: _piscina(),
              state: PiscinaReportState.completed,
              syncGroup: group,
              onTap: () {},
            ),
          ),
        );
        await envolver(tester, card(g));
        expect(find.text('Reporte completado'), findsNothing);

        // El motor reintenta y el grupo sale de «Necesita atención».
        await envolver(tester, card(null));
        expect(find.text('Reporte completado'), findsOneWidget);
        expect(find.byIcon(Icons.check_circle), findsOneWidget);
      },
    );

    testWidgets('con el borde de «Seguir con los reportes» no se contradice', (
      tester,
    ) async {
      final g = await grupoConAtencion(tester);
      await envolver(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: PoolCard(
              piscina: _piscina(),
              state: PiscinaReportState.completed,
              syncGroup: g,
              isHighlighted: true,
              onTap: () {},
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Reporte completado'), findsNothing);
    });
  });
}
