// test/presentation/widgets/drafts_recovery_dialog_test.dart
//
// SYNC-05 (D-20): el aviso cuando el archivo de borradores quedó apartado dice
// qué pasó y qué hacer, y se cierra.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/widgets/drafts_recovery_dialog.dart';

void main() {
  Future<void> abrir(WidgetTester tester, {double textScale = 1}) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showDraftsRecoveryDialog(context),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('muestra qué pasó y qué hacer, y se cierra con Entendido', (
    tester,
  ) async {
    await abrir(tester);

    expect(find.text(kDraftsRecoveryTitle), findsOneWidget);
    expect(find.textContaining('Guardamos una copia'), findsOneWidget);
    expect(find.textContaining('avisá a tu supervisor'), findsOneWidget);

    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(find.text(kDraftsRecoveryTitle), findsNothing);
  });

  testWidgets('con texto al 200 % no desborda y el botón sigue accesible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await abrir(tester, textScale: 2);

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Entendido'));
    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(find.text(kDraftsRecoveryTitle), findsNothing);
  });
}
