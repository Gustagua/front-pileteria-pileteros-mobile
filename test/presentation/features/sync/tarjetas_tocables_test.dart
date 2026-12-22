// Tarjetas que se ven tocables y estado coherente entre pantallas (mobile#118,
// seguimiento del QA de #73): un reporte que solo está en el teléfono se ve
// como lo que es, algo que se toca para ver su envío, y una pileta no dice
// «Reporte completado» si su reporte necesita atención.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/widgets/pool_card.dart';
import 'package:gpg/presentation/features/reports/widgets/report_card.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import 'fake_sync_engine.dart';

final _ts = DateTime.utc(2026, 12, 20, 17);

Reporte _reporte() => Reporte(
  id: 0,
  piscinaId: 7,
  pileteroId: 'u1',
  estado: EstadoReporte.bueno,
  realizadoEn: _ts,
  clientLocalId: 'r1',
  createdAt: _ts,
  updatedAt: _ts,
);

Piscina _piscina() => Piscina(
  id: 7,
  cuentaId: 'c1',
  nombre: 'Pileta Norte',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

double _luminancia(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contraste(Color a, Color b) {
  final la = _luminancia(a);
  final lb = _luminancia(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  late SyncRig rig;
  late SyncStatusController controller;

  setUp(() {
    rig = SyncRig();
    controller = rig.controller();
  });
  tearDown(() => controller.dispose());

  /// El grupo de un reporte `r1` en el estado pedido.
  Future<SyncGroup> groupOf(
    WidgetTester tester, {
    bool attention = false,
  }) async {
    await tester.runAsync(() async {
      await rig.store.enqueueAll([
        NewJob(
          id: 'r1',
          type: JobType.report,
          ownerId: 'u1',
          createdAt: _ts,
          group: 'r1',
          payload: const {'p_piscina_id': 7},
        ),
        if (attention)
          NewJob(
            id: 'r1-f1',
            type: JobType.photo,
            ownerId: 'u1',
            createdAt: _ts,
            group: 'r1',
            dependsOn: const ['r1'],
            payload: const {'bytes': 100},
          ),
      ]);
      if (attention) {
        await rig.markDone(['r1']);
        await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
      }
      await controller.start();
    });
    return controller.overview!.groups.single;
  }

  Future<void> pump(
    WidgetTester tester,
    Widget card, {
    ThemeData? theme,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(360, 800),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(body: SingleChildScrollView(child: card)),
        ),
      ),
    );
  }

  Text titulo(WidgetTester tester) =>
      tester.widget<Text>(find.text('Hotel Sol - Pileta Norte'));

  group('ReportCard de un reporte solo en el teléfono', () {
    Widget card(SyncGroup g, {VoidCallback? onTap, bool queued = true}) =>
        ReportCard(
          reporte: _reporte(),
          hotelNombre: 'Hotel Sol',
          piscinaNombre: 'Pileta Norte',
          syncGroup: g,
          isQueued: queued,
          onTap: onTap ?? () {},
        );

    testWidgets('el título y el ícono van con el color normal, no el gris', (
      tester,
    ) async {
      final g = await groupOf(tester);
      await pump(tester, card(g), theme: GustaguaTheme.light);

      final scheme = Theme.of(tester.element(find.byType(ReportCard))).colorScheme;
      // El color de siempre del tema, sin el gris de «deshabilitado».
      final base = Theme.of(
        tester.element(find.byType(ReportCard)),
      ).textTheme.titleMedium?.color;
      expect(titulo(tester).style?.color, base);
      final poolIcon = tester.widget<Icon>(find.byIcon(Icons.pool));
      expect(poolIcon.color, scheme.primary);
      final material = tester.widget<Material>(
        find.descendant(
          of: find.byType(ReportCard),
          matching: find.byType(Material),
        ).first,
      );
      expect(material.color, Theme.of(tester.element(find.byType(ReportCard))).cardColor);
    });

    testWidgets('dice «Ver envío» con una flecha y el estado sigue a la vista', (
      tester,
    ) async {
      final g = await groupOf(tester);
      await pump(tester, card(g));

      expect(find.text(kReportCardViewSyncLabel), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward), findsOneWidget);
      expect(find.text('En el teléfono'), findsOneWidget);
      expect(find.text('Pendiente'), findsNothing);
    });

    testWidgets('el nombre accesible dice qué abre', (tester) async {
      final handle = tester.ensureSemantics();
      final g = await groupOf(tester);
      await pump(tester, card(g));

      final semantics = tester.getSemantics(find.byType(InkWell));
      expect(semantics.label, contains('Ver envío'));
      expect(
        find.bySemanticsLabel('Estado del envío: En el teléfono'),
        findsOneWidget,
      );
      expect(
        semantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      handle.dispose();
    });

    for (final oscuro in [false, true]) {
      testWidgets('«Ver envío» cumple AA (4,5:1), tema ${oscuro ? "oscuro" : "claro"}', (
        tester,
      ) async {
        final g = await groupOf(tester);
        await pump(
          tester,
          card(g),
          theme: oscuro ? GustaguaTheme.dark : GustaguaTheme.light,
        );

        final theme = Theme.of(tester.element(find.byType(ReportCard)));
        final texto = tester.widget<Text>(find.text(kReportCardViewSyncLabel));
        final fondo = theme.cardColor.withValues(alpha: 1);
        expect(_contraste(texto.style!.color!, fondo), greaterThanOrEqualTo(4.5));
        final tituloColor = titulo(tester).style?.color ?? theme.colorScheme.onSurface;
        expect(_contraste(tituloColor, fondo), greaterThanOrEqualTo(4.5));
      });
    }

    testWidgets('tocarla abre el envío; dos toques seguidos no se pierden', (
      tester,
    ) async {
      final g = await groupOf(tester);
      var taps = 0;
      await pump(tester, card(g, onTap: () => taps++));

      await tester.tap(find.text(kReportCardViewSyncLabel));
      await tester.tap(find.text(kReportCardViewSyncLabel));
      await tester.pump();

      expect(taps, 2);
    });

    testWidgets('con «Necesita atención» sigue tocable y dice el estado', (
      tester,
    ) async {
      final g = await groupOf(tester, attention: true);
      var taps = 0;
      await pump(tester, card(g, onTap: () => taps++));

      expect(find.text('Necesita atención'), findsOneWidget);
      expect(find.text(kReportCardViewSyncLabel), findsOneWidget);
      await tester.tap(find.text('Necesita atención'));
      expect(taps, 1);
    });

    testWidgets('con texto al 200 % y nombres largos no hay desbordes', (
      tester,
    ) async {
      final g = await groupOf(tester, attention: true);
      await pump(
        tester,
        ReportCard(
          reporte: _reporte(),
          hotelNombre: 'Hotel Gran Palacio de las Termas y Spa',
          piscinaNombre: 'Piscina climatizada exterior número uno',
          syncGroup: g,
          isQueued: true,
          onTap: () {},
        ),
        textScale: 2,
      );

      expect(tester.takeException(), isNull);
      expect(find.text(kReportCardViewSyncLabel), findsOneWidget);
    });

    testWidgets('un reporte del servidor no lleva «Ver envío»', (tester) async {
      final g = await groupOf(tester, attention: true);
      await pump(tester, card(g, queued: false));

      expect(find.text(kReportCardViewSyncLabel), findsNothing);
      expect(find.text('Necesita atención'), findsOneWidget);
    });
  });

  group('PoolCard con el reporte completado', () {
    Widget card(SyncGroup? g, {PiscinaReportState? state}) => PoolCard(
      piscina: _piscina(),
      state: state ?? PiscinaReportState.completed,
      syncGroup: g,
    );

    testWidgets('si necesita atención no hay insignia verde ni «completado»', (
      tester,
    ) async {
      final g = await groupOf(tester, attention: true);
      await pump(tester, card(g));

      expect(find.text('Reporte completado'), findsNothing);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      // El mismo estado, con el mismo texto, que en «Reportes».
      expect(find.text('Necesita atención'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
    });

    testWidgets('con otro estado de envío conserva «Reporte completado»', (
      tester,
    ) async {
      final g = await groupOf(tester);
      await pump(tester, card(g));

      expect(find.text('Reporte completado'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.text('En el teléfono'), findsOneWidget);
    });

    testWidgets('con un borrador en curso no toca su texto', (tester) async {
      final g = await groupOf(tester, attention: true);
      await pump(tester, card(g, state: PiscinaReportState.inProgress));

      expect(find.text('Continuar reporte'), findsOneWidget);
      expect(find.text('Necesita atención'), findsOneWidget);
    });

    testWidgets('sigue tocable y sin desbordes a texto 200 %', (tester) async {
      final g = await groupOf(tester, attention: true);
      var taps = 0;
      await pump(
        tester,
        PoolCard(
          piscina: _piscina(),
          state: PiscinaReportState.completed,
          syncGroup: g,
          onTap: () => taps++,
        ),
        textScale: 2,
      );

      await tester.tap(find.text('Necesita atención'));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });
  });
}
