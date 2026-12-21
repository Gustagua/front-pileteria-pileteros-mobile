// Tarjetas de la vista de detalle de un reporte (extraídas de ReportDetailView):
// cada una muestra lo que recibe, sin leer servicios.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/reports/widgets/report_detail_items.dart';
import 'package:gpg/presentation/features/reports/widgets/report_detail_sections.dart';
import 'package:gustagua_core/gustagua_core.dart';

final _ts = DateTime(2026, 12, 21, 9, 5);

Reporte _reporte({
  List<ReporteMedicion>? mediciones,
  List<ReporteItem>? items,
  List<ReporteTarea>? tareas,
  String? observaciones,
  String? revisorId,
  DateTime? revisadoEn,
}) => Reporte(
  id: 5,
  piscinaId: 7,
  pileteroId: 'p1',
  estado: EstadoReporte.bueno,
  observaciones: observaciones,
  realizadoEn: _ts,
  revisadoEn: revisadoEn,
  revisorId: revisorId,
  createdAt: _ts,
  updatedAt: _ts,
  mediciones: mediciones,
  items: items,
  tareas: tareas,
  piscinaNombre: 'Piscina principal',
  cuentaNombre: 'Hotel Sol',
  pileteroNombre: 'Ana',
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  // Ancho de tablet chica: la fuente de test (Ahem) es más ancha que la real y
  // desbordaría las filas sin `Expanded` que ya tenía la vista original.
  tester.view.physicalSize = const Size(720, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void main() {
  testWidgets(
    'la tarjeta de datos muestra hotel, piscina, fecha, hora y piletero',
    (tester) async {
      await _pump(tester, ReportDetailInfoCard(reporte: _reporte()));

      expect(find.text('Hotel Sol'), findsOneWidget);
      expect(find.text('Piscina principal'), findsOneWidget);
      expect(find.text('21/12/2026'), findsOneWidget);
      expect(find.text('09:05'), findsOneWidget);
      expect(find.text('Ana'), findsOneWidget);
    },
  );

  testWidgets('las mediciones aparecen con su valor y unidad', (tester) async {
    final reporte = _reporte(
      mediciones: [
        ReporteMedicion(medicionTipoId: 1, valorDecimal: 7.4, tipoCodigo: 'ph'),
        ReporteMedicion(
          medicionTipoId: 2,
          valorDecimal: 1.5,
          tipoCodigo: 'cloro_libre',
        ),
        ReporteMedicion(
          medicionTipoId: 3,
          valorEntero: 3200,
          tipoCodigo: 'sal_ppm',
        ),
      ],
    );

    await _pump(tester, ReportDetailMedicionesCard(reporte: reporte));

    expect(find.text('7.4'), findsOneWidget);
    expect(find.text('1.5 ppm'), findsOneWidget);
    expect(find.text('3200 ppm'), findsOneWidget);
    expect(find.text('Temp'), findsNothing);
  });

  testWidgets(
    'las tareas resuelven el nombre en el catálogo o muestran el número',
    (tester) async {
      final reporte = _reporte(
        tareas: [ReporteTarea(tareaId: 3), ReporteTarea(tareaId: 9)],
      );
      final tareasMap = {
        3: Tarea(
          id: 3,
          nombre: 'Limpiar filtro',
          orden: 0,
          requiereFoto: false,
          activo: true,
          createdAt: _ts,
          updatedAt: _ts,
        ),
      };

      await _pump(
        tester,
        ReportDetailTareasCard(reporte: reporte, tareasMap: tareasMap),
      );

      expect(find.text('Limpiar filtro'), findsOneWidget);
      expect(find.text('Tarea #9'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    },
  );

  testWidgets('el reporte sin revisor figura como pendiente de revisión', (
    tester,
  ) async {
    await _pump(tester, ReportDetailRevisionCard(reporte: _reporte()));

    expect(find.text('Pendiente de revisión'), findsOneWidget);
  });

  testWidgets('el reporte revisado muestra la fecha de revisión', (
    tester,
  ) async {
    await _pump(
      tester,
      ReportDetailRevisionCard(
        reporte: _reporte(revisorId: 'r1', revisadoEn: DateTime(2026, 12, 22)),
      ),
    );

    expect(find.text('Revisado el 22/12/2026'), findsOneWidget);
  });

  group('productos', () {
    Widget card({
      List<ReporteItem>? items,
      bool canAdd = false,
      double? hoursLeft,
      bool checking = false,
      bool adding = false,
      VoidCallback? onAdd,
    }) => ReportDetailProductosCard(
      reporte: _reporte(items: items),
      itemsMap: const {},
      marcasMap: const {},
      unidadesMap: const {},
      canAdd: canAdd,
      hoursLeft: hoursLeft,
      isCheckingPermission: checking,
      isAddingProduct: adding,
      onAddProduct: onAdd ?? () {},
    );

    testWidgets('sin productos y sin permiso: solo el aviso de vacío', (
      tester,
    ) async {
      await _pump(tester, card());

      expect(find.text('No se registraron productos'), findsOneWidget);
      expect(find.text('Agregar'), findsNothing);
    });

    testWidgets('con permiso: botón Agregar, tiempo restante y toque', (
      tester,
    ) async {
      var toques = 0;
      await _pump(
        tester,
        card(canAdd: true, hoursLeft: 2.5, onAdd: () => toques++),
      );

      expect(
        find.text('Puedes agregar productos por 2.5h más'),
        findsOneWidget,
      );
      await tester.tap(find.text('Agregar'));
      expect(toques, 1);
    });

    testWidgets(
      'mientras agrega, el botón queda deshabilitado (sin doble envío)',
      (tester) async {
        var toques = 0;
        await _pump(
          tester,
          card(canAdd: true, adding: true, onAdd: () => toques++),
        );

        final boton = tester.widget<TextButton>(
        find.byWidgetPredicate((w) => w is TextButton),
      );
        expect(boton.onPressed, isNull);
        await tester.tap(find.text('Agregar'), warnIfMissed: false);
        expect(toques, 0);
      },
    );

    testWidgets(
      'mientras verifica el permiso no ofrece agregar y muestra progreso',
      (tester) async {
        await _pump(tester, card(canAdd: true, checking: true));

        expect(find.text('Agregar'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
      },
    );

    testWidgets(
      'los productos usan el snapshot y la cantidad sin decimales sobrantes',
      (tester) async {
        await _pump(
          tester,
          card(
            items: [
              ReporteItem(
                itemId: 1,
                cantidadUsada: 2,
                nombreSnapshot: 'Cloro granulado',
                marcaSnapshot: 'Acme',
              ),
              ReporteItem(itemId: 2, cantidadUsada: 1.5),
            ],
          ),
        );

        expect(find.text('Cloro granulado'), findsOneWidget);
        expect(find.text('Acme'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        expect(find.text('Producto #2'), findsOneWidget);
        expect(find.text('1.5'), findsOneWidget);
      },
    );
  });
}
