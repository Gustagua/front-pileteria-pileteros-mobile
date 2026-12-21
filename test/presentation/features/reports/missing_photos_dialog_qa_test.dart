// test/presentation/features/reports/missing_photos_dialog_qa_test.dart
//
// QA #42 (SYNC-26): accesibilidad A/AA, tamaños y casos límite del aviso «Falta
// una foto» / «Faltan N fotos», con el tema real de la app (claro y oscuro).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/reports/views/widgets/missing_photos_dialog.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

void main() {
  late List<MissingPhotosChoice?> answers;

  Future<void> abrir(
    WidgetTester tester, {
    int count = 1,
    ThemeData? theme,
    double textScale = 1,
  }) async {
    answers = [];
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? GustaguaTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async => answers.add(
                await showMissingPhotosDialog(context, count: count),
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  for (final entry in {
    'claro': GustaguaTheme.light,
    'oscuro': GustaguaTheme.dark,
  }.entries) {
    for (final count in [1, 12]) {
      testWidgets(
        'tema ${entry.key}, $count foto(s): toque, etiqueta y contraste',
        (tester) async {
          final handle = tester.ensureSemantics();
          await abrir(tester, count: count, theme: entry.value);

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        },
      );
    }
  }

  testWidgets('el título queda expuesto a lectores de pantalla', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await abrir(tester, count: 2);

    expect(find.bySemanticsLabel('Faltan 2 fotos'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('en 320x568 con texto al 200 % y una foto, se alcanzan los dos '
      'botones', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await abrir(tester, textScale: 2);

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Volver a sacarla'));
    await tester.ensureVisible(find.text('Enviar sin esa foto'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('el botón atrás del sistema cierra sin elegir (null) y se puede '
      'volver a abrir', (tester) async {
    await abrir(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(answers, [null]);

    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Falta una foto'), findsOneWidget);
  });

  testWidgets('dos toques seguidos en «Enviar sin esa foto» responden una '
      'sola vez', (tester) async {
    await abrir(tester);

    await tester.tap(find.text('Enviar sin esa foto'));
    await tester.tap(find.text('Enviar sin esa foto'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(answers, [MissingPhotosChoice.sendWithout]);
    expect(find.text('abrir'), findsOneWidget);
  });

  testWidgets('«Volver a sacarla» y «Enviar sin esa foto» no se pisan: toques '
      'en cada uno dan su respuesta', (tester) async {
    await abrir(tester);
    await tester.tap(find.text('Volver a sacarla'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar sin esa foto'));
    await tester.pumpAndSettle();

    expect(answers, [
      MissingPhotosChoice.retake,
      MissingPhotosChoice.sendWithout,
    ]);
  });
}
