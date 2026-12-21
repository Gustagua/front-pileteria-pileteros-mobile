// test/presentation/features/reports/missing_photos_dialog_test.dart
//
// SYNC-26 (mobile#42; decisión del orquestador, 21/12/2026): al enviar con una
// foto sin archivo, el piletero elige «Volver a sacarla» o «Enviar sin esa
// foto», con la constancia «1 foto no se pudo enviar». Nunca en silencio.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/reports/views/widgets/missing_photos_dialog.dart';

void main() {
  Future<Future<MissingPhotosChoice?> Function()> abrir(
    WidgetTester tester, {
    required int count,
    double textScale = 1,
  }) async {
    MissingPhotosChoice? choice;
    var answered = false;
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
              onPressed: () async {
                choice = await showMissingPhotosDialog(context, count: count);
                answered = true;
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    return () async {
      expect(answered, isTrue);
      return choice;
    };
  }

  testWidgets('una foto: dice qué pasó, qué hacer y qué verá el supervisor', (
    tester,
  ) async {
    await abrir(tester, count: 1);
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    expect(find.text('Falta una foto'), findsOneWidget);
    expect(find.textContaining('ya no está en el teléfono'), findsOneWidget);
    expect(find.textContaining('«1 foto no se pudo enviar»'), findsOneWidget);
    expect(find.textContaining('Tu borrador sigue guardado'), findsOneWidget);
    expect(find.text('Volver a sacarla'), findsOneWidget);
    expect(find.text('Enviar sin esa foto'), findsOneWidget);
  });

  testWidgets('varias fotos: textos en plural', (tester) async {
    await abrir(tester, count: 3);
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    expect(find.text('Faltan 3 fotos'), findsOneWidget);
    expect(
      find.textContaining('«3 fotos no se pudieron enviar»'),
      findsOneWidget,
    );
    expect(find.text('Volver a sacarlas'), findsOneWidget);
    expect(find.text('Enviar sin esas fotos'), findsOneWidget);
  });

  testWidgets('«Volver a sacarla» devuelve retake', (tester) async {
    final result = await abrir(tester, count: 1);
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Volver a sacarla'));
    await tester.pumpAndSettle();

    expect(await result(), MissingPhotosChoice.retake);
    expect(find.text('Falta una foto'), findsNothing);
  });

  testWidgets('«Enviar sin esa foto» devuelve sendWithout', (tester) async {
    final result = await abrir(tester, count: 1);
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Enviar sin esa foto'));
    await tester.pumpAndSettle();

    expect(await result(), MissingPhotosChoice.sendWithout);
  });

  testWidgets('cerrar el aviso sin elegir no envía ni quita nada', (
    tester,
  ) async {
    final result = await abrir(tester, count: 1);
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(2, 2)); // fuera del diálogo
    await tester.pumpAndSettle();

    expect(await result(), isNull);
  });

  testWidgets('en 320x568 con texto al 200 % los dos botones se alcanzan', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await abrir(tester, count: 3, textScale: 2);
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Enviar sin esas fotos'));
    await tester.tap(find.text('Enviar sin esas fotos'));
    await tester.pumpAndSettle();
    expect(find.text('Faltan 3 fotos'), findsNothing);
  });
}
