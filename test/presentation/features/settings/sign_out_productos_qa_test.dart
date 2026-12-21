// test/presentation/features/settings/sign_out_productos_qa_test.dart
//
// QA de SYNC-25 (mobile#33, PR #104): el aviso de «Cerrar sesión» cuando
// quedan productos sin enviar. Textos, tamaños, accesibilidad y capturas.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/application/usecases/auth/request_sign_out_use_case.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/presentation/features/settings/sign_out_texts.dart';
import 'package:gpg/presentation/features/settings/widgets/sign_out_dialogs.dart';

/// Las capturas solo se sacan si se define `QA_SHOTS=<carpeta>` (fuera del
/// repo o ignorada por git): nunca se commitean.
final _shots = Platform.environment['QA_SHOTS'];

Future<void> _loadFont() async {
  const path = '/sdks/flutter/bin/cache/artifacts/material_fonts';
  final regular = File('$path/Roboto-Regular.ttf');
  final bold = File('$path/Roboto-Bold.ttf');
  if (!regular.existsSync()) return;
  final loader = FontLoader('Roboto')
    ..addFont(Future.value(ByteData.sublistView(regular.readAsBytesSync())));
  if (bold.existsSync()) {
    loader.addFont(Future.value(ByteData.sublistView(bold.readAsBytesSync())));
  }
  await loader.load();
}

final _boundary = GlobalKey();

Future<void> _pump(
  WidgetTester tester,
  PendingUploads pending, {
  Size size = const Size(360, 800),
  double textScale = 1,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          fontFamily: 'Roboto',
          brightness: brightness,
          colorSchemeSeed: Colors.blue,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showSignOutBlockedDialog(
                  context,
                  SignOutBlockedByPending(pending),
                ),
                child: const Text('Cerrar sesión'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Cerrar sesión'));
  await tester.pumpAndSettle();
}

Future<void> _shot(WidgetTester tester, String name) async {
  final folder = _shots;
  if (folder == null) return;
  await tester.runAsync(() async {
    final render =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$folder/$name.png')..createSync(recursive: true);
    file.writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(_loadFont);

  const soloProductos = PendingUploads(products: 3);
  const mezcla = PendingUploads(
    reports: 2,
    photos: 5,
    products: 1,
    needAttention: 1,
  );

  group('textos con productos', () {
    test('uno solo, singular', () {
      expect(describePending(const PendingUploads(products: 1)), '1 producto');
    });

    test('dos clases: «y» entre las dos, sin coma', () {
      expect(
        describePending(const PendingUploads(reports: 1, products: 2)),
        '1 reporte y 2 productos',
      );
    });

    test('tres clases: comas y «y» al final', () {
      expect(describePending(mezcla), '2 reportes, 5 fotos y 1 producto');
    });

    test('el aviso con solo productos dice cuántos y qué hacer', () {
      final body = signOutBlockedBody(soloProductos);
      expect(body, contains('3 productos sin enviar'));
      expect(body, contains('Conectate a internet'));
      expect(body, isNot(contains('Se perderán')));
    });

    test('el aviso de «no se pudo revisar» nombra también los productos', () {
      expect(signOutUnknownBody, contains('productos'));
    });
  });

  group('aviso en pantalla (360x800)', () {
    testWidgets('solo productos: título, cuerpo y un botón', (tester) async {
      await _pump(tester, soloProductos);

      expect(find.text(signOutBlockedTitle), findsOneWidget);
      expect(find.textContaining('3 productos sin enviar'), findsOneWidget);
      expect(find.text('Entendido'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shot(tester, 'sign_out_productos_360_claro');
    });

    testWidgets('mezcla con uno rechazado, tema oscuro', (tester) async {
      await _pump(tester, mezcla, brightness: Brightness.dark);

      expect(
        find.textContaining('2 reportes, 5 fotos y 1 producto'),
        findsOneWidget,
      );
      expect(find.textContaining('1 no se pudo enviar'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shot(tester, 'sign_out_mezcla_360_oscuro');
    });

    testWidgets('texto al 200 % en un teléfono chico no recorta', (
      tester,
    ) async {
      await _pump(
        tester,
        const PendingUploads(
          reports: 12,
          photos: 48,
          products: 9,
          needAttention: 4,
        ),
        size: const Size(320, 568),
        textScale: 2,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Entendido'), findsOneWidget);
      await _shot(tester, 'sign_out_mezcla_320_200');
    });

    testWidgets('teléfono grande 412x915 con la mezcla', (tester) async {
      await _pump(tester, mezcla, size: const Size(412, 915));

      expect(tester.takeException(), isNull);
      await _shot(tester, 'sign_out_mezcla_412_claro');
    });

    testWidgets('accesibilidad: toque, etiqueta y contraste', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, mezcla);

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      handle.dispose();
    });

    testWidgets('«Entendido» cierra el aviso y se puede volver a abrir', (
      tester,
    ) async {
      await _pump(tester, soloProductos);

      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(find.text(signOutBlockedTitle), findsNothing);

      await tester.tap(find.text('Cerrar sesión'));
      await tester.pumpAndSettle();
      expect(find.text(signOutBlockedTitle), findsOneWidget);
    });
  });
}
