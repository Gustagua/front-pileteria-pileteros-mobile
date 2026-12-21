// Tarjeta de hotel de la lista de cuentas (extraída de HotelsListView).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/hotels/widgets/hotel_card.dart';
import 'package:gustagua_core/gustagua_core.dart';

final _ts = DateTime(2026, 12, 21);

Cuenta _cuenta({String? direccion}) => Cuenta(
  id: 'c1',
  tipo: TipoCuenta.empresa,
  nombre: 'Hotel Sol',
  direccion: direccion,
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
  testWidgets('muestra nombre, dirección y cantidad de piscinas', (
    tester,
  ) async {
    await _pump(
      tester,
      HotelCard(
        cuenta: _cuenta(direccion: 'Av. Costanera 123'),
        piscinasCount: 3,
        onTap: () {},
      ),
    );

    expect(find.text('Hotel Sol'), findsOneWidget);
    expect(find.text('Av. Costanera 123'), findsOneWidget);
    expect(find.text('3 piscinas'), findsOneWidget);
    expect(find.text('Ver piscinas'), findsOneWidget);
  });

  testWidgets(
    'una sola piscina va en singular y sin dirección no hay fila de dirección',
    (tester) async {
      await _pump(
        tester,
        HotelCard(cuenta: _cuenta(), piscinasCount: 1, onTap: () {}),
      );

      expect(find.text('1 piscina'), findsOneWidget);
      expect(find.byIcon(Icons.location_on_outlined), findsNothing);
    },
  );

  testWidgets('con piscinas completadas muestra el avance', (tester) async {
    await _pump(
      tester,
      HotelCard(
        cuenta: _cuenta(),
        piscinasCount: 4,
        completedCount: 2,
        onTap: () {},
      ),
    );

    expect(find.text('2/4'), findsOneWidget);
  });

  testWidgets('tocar la tarjeta avisa', (tester) async {
    var toques = 0;
    await _pump(
      tester,
      HotelCard(cuenta: _cuenta(), piscinasCount: 2, onTap: () => toques++),
    );

    await tester.tap(find.text('Hotel Sol'));
    expect(toques, 1);
  });
}
