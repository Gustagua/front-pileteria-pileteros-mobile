// QA de #10 (G-25): botón de orden, modal de filtros y tarjeta de reporte que
// salieron de `reports_list_view.dart`, y la animación de éxito de piscinas.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/pools/widgets/success_animation_overlay.dart';
import 'package:gpg/presentation/features/reports/widgets/report_card.dart';
import 'package:gpg/presentation/features/reports/widgets/report_filter_modals.dart';
import 'package:gpg/presentation/features/reports/widgets/report_sort_button.dart';
import 'package:gustagua_core/gustagua_core.dart';

final _ts = DateTime(2026, 12, 21, 9, 5);

Reporte _reporte({dynamic id = 5, String? revisorId}) => Reporte(
  id: id,
  piscinaId: 7,
  pileteroId: 'p1',
  estado: EstadoReporte.bueno,
  realizadoEn: _ts,
  revisorId: revisorId,
  createdAt: _ts,
  updatedAt: _ts,
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double textScale = 1.0,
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
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  group('ReportSortButton', () {
    testWidgets('muestra el orden actual y, al elegir otro, avisa y cierra', (
      tester,
    ) async {
      final elegidos = <SortOption>[];
      await _pump(
        tester,
        Center(
          child: ReportSortButton(
            currentSort: SortOption.fechaDesc,
            onSortChanged: elegidos.add,
          ),
        ),
      );

      expect(find.text(SortOption.fechaDesc.shortLabel), findsOneWidget);
      expect(find.byIcon(Icons.arrow_downward), findsOneWidget);

      await tester.tap(find.text(SortOption.fechaDesc.shortLabel));
      await tester.pumpAndSettle();
      for (final o in SortOption.values) {
        expect(find.text(o.label), findsOneWidget);
      }

      await tester.tap(find.text(SortOption.idAsc.label));
      await tester.pumpAndSettle();
      expect(elegidos, [SortOption.idAsc]);
      expect(find.text(SortOption.idAsc.label), findsNothing); // se cerró
    });

    testWidgets(
      'QA #10: el botón de orden fija tapTargetSize shrinkWrap y minimumSize cero: alto de ~34 dp (preexistente, igual en develop) [prueba: el botón mide al menos 48 dp de alto (guía de toque de Android)]',
      skip: true,
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
          tester,
          Center(
            child: ReportSortButton(
              currentSort: SortOption.fechaDesc,
              onSortChanged: (_) {},
            ),
          ),
        );
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        handle.dispose();
      },
    );
  });

  group('ReportFilterOptionsModal', () {
    const estado = FilterOptions.estado;

    Widget modal({
      required Set<String> selected,
      required void Function(List<FilterOption>) onApply,
      VoidCallback? onBack,
    }) => ReportFilterOptionsModal(
      type: FilterType.estado,
      title: 'Estado de la pileta',
      options: estado,
      selectedIds: selected,
      onApply: onApply,
      onBack: onBack ?? () {},
    );

    testWidgets('sin selección dice «Cerrar» y no ofrece «Limpiar»', (
      tester,
    ) async {
      await _pump(tester, modal(selected: {}, onApply: (_) {}));
      expect(find.text('Cerrar'), findsOneWidget);
      expect(find.text('Limpiar'), findsNothing);
    });

    testWidgets('estado admite una sola opción: elegir otra reemplaza la '
        'anterior; tocar la elegida la quita', (tester) async {
      List<FilterOption>? aplicado;
      await _pump(tester, modal(selected: {}, onApply: (s) => aplicado = s));

      await tester.tap(find.text(estado[0].label));
      await tester.pump();
      await tester.tap(find.text(estado[1].label));
      await tester.pump();
      expect(find.text('Aplicar (1)'), findsOneWidget);

      await tester.tap(find.text('Aplicar (1)'));
      await tester.pumpAndSettle();
      expect(aplicado!.map((o) => o.id), [estado[1].id]);
    });

    testWidgets('«Limpiar» deja la selección vacía y vuelve a «Cerrar»', (
      tester,
    ) async {
      await _pump(tester, modal(selected: {estado[0].id}, onApply: (_) {}));
      expect(find.text('Aplicar (1)'), findsOneWidget);

      await tester.tap(find.text('Limpiar'));
      await tester.pump();
      expect(find.text('Cerrar'), findsOneWidget);
      expect(find.text('Limpiar'), findsNothing);
    });

    testWidgets('la flecha avisa «Volver a categorías»', (tester) async {
      var back = 0;
      await _pump(
        tester,
        modal(selected: {}, onApply: (_) {}, onBack: () => back++),
      );
      await tester.tap(find.byTooltip('Volver a categorías'));
      await tester.pump();
      expect(back, 1);
    });

    testWidgets(
      'QA #10: el botón de cerrar (Icons.close) del modal de filtros no tiene tooltip ni Semantics (preexistente, igual en develop) [prueba: los botones de ícono del encabezado tienen etiqueta para lector de pantalla]',
      skip: true,
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, modal(selected: {}, onApply: (_) {}));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      },
    );
  });

  group('ReportCard', () {
    testWidgets('reporte subido y sin revisar: se puede abrir', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        SingleChildScrollView(
          child: ReportCard(
            reporte: _reporte(),
            hotelNombre: 'Hotel Sol',
            piscinaNombre: 'Principal',
            onTap: () => taps++,
          ),
        ),
      );
      expect(find.text('Hotel Sol - Principal'), findsOneWidget);
      expect(find.text('#5'), findsOneWidget);
      await tester.tap(find.text('#5'));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('un id numérico nunca cuenta como reporte local', (
      tester,
    ) async {
      final card = ReportCard(
        reporte: _reporte(),
        hotelNombre: 'H',
        piscinaNombre: 'P',
        onTap: () {},
      );
      expect(card.isPendingUpload, isFalse);
      expect(card.isFinalized, isFalse);
    });

    testWidgets('reporte ya revisado: no abre', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        SingleChildScrollView(
          child: ReportCard(
            reporte: _reporte(revisorId: 'r1'),
            hotelNombre: 'Hotel Sol',
            piscinaNombre: 'Principal',
            onTap: () => taps++,
          ),
        ),
      );
      await tester.tap(find.text('#5'));
      await tester.pump();
      expect(taps, 0);
    });

    testWidgets('nombres muy largos y texto al 200 %: sin desbordes', (
      tester,
    ) async {
      await _pump(
        tester,
        SingleChildScrollView(
          child: ReportCard(
            reporte: _reporte(),
            hotelNombre: 'Hotel Gran Palacio de las Termas y Spa Internacional',
            piscinaNombre: 'Piscina climatizada exterior número uno',
            onTap: () {},
          ),
        ),
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('SuccessAnimationOverlay', () {
    testWidgets('al terminar avisa una sola vez', (tester) async {
      var done = 0;
      await _pump(tester, SuccessAnimationOverlay(onComplete: () => done++));
      expect(done, 0);
      await tester.pump(const Duration(milliseconds: 1600));
      expect(done, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(done, 1);
    });

    testWidgets('si se cierra antes de terminar no avisa ni falla', (
      tester,
    ) async {
      var done = 0;
      await _pump(tester, SuccessAnimationOverlay(onComplete: () => done++));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      expect(done, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
