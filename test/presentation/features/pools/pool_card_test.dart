// Tarjeta de piscina de la lista de la cuenta (extraída de PoolsListView).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/pools/viewmodels/pools_list_viewmodel.dart';
import 'package:gpg/presentation/features/pools/widgets/pool_card.dart';
import 'package:gustagua_core/gustagua_core.dart';

final _ts = DateTime(2026, 12, 21);

Piscina _piscina({int? litros, String? ubicacion}) => Piscina(
  id: 7,
  cuentaId: 'c1',
  nombre: 'Piscina principal',
  litros: litros,
  ubicacion: ubicacion,
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Future<void> _pump(WidgetTester tester, Widget card) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: card)),
    ),
  );
}

void main() {
  testWidgets('sin reporte: ofrece crearlo y no muestra ícono de estado', (
    tester,
  ) async {
    await _pump(
      tester,
      PoolCard(
        piscina: _piscina(litros: 25000, ubicacion: 'Terraza'),
        state: PiscinaReportState.notStarted,
      ),
    );

    expect(find.text('Piscina principal'), findsOneWidget);
    expect(find.text('Terraza'), findsOneWidget);
    expect(find.text('25K litros'), findsOneWidget);
    expect(find.text('Crear reporte'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
  });

  testWidgets('con borrador: continuar reporte', (tester) async {
    await _pump(
      tester,
      PoolCard(piscina: _piscina(), state: PiscinaReportState.inProgress),
    );

    expect(find.text('Continuar reporte'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
  });

  testWidgets('completado: lo dice y marca el ícono de check', (tester) async {
    await _pump(
      tester,
      PoolCard(piscina: _piscina(), state: PiscinaReportState.completed),
    );

    expect(find.text('Reporte completado'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('los litros se abrevian en miles y millones', (tester) async {
    await _pump(
      tester,
      PoolCard(
        piscina: _piscina(litros: 1500000),
        state: PiscinaReportState.notStarted,
      ),
    );
    expect(find.text('1.5M litros'), findsOneWidget);

    await _pump(
      tester,
      PoolCard(
        piscina: _piscina(litros: 800),
        state: PiscinaReportState.notStarted,
      ),
    );
    expect(find.text('800 litros'), findsOneWidget);
  });

  testWidgets('tocar la tarjeta avisa una sola vez por toque', (tester) async {
    var toques = 0;
    await _pump(
      tester,
      PoolCard(
        piscina: _piscina(),
        state: PiscinaReportState.notStarted,
        onTap: () => toques++,
      ),
    );

    await tester.tap(find.text('Piscina principal'));
    expect(toques, 1);
  });
}
