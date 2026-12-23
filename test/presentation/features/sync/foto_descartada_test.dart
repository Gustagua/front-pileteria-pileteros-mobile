// test/presentation/features/sync/foto_descartada_test.dart
//
// Decisiones del orquestador sobre el QA de mobile#147 (23/12/2026):
// - una foto que el servidor ya descartó solo se puede exportar o descartar;
// - al descartar una foto sacada de nuevo cuando la original ya había llegado,
//   la app lo dice.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import 'fake_sync_engine.dart';

const _gone =
    'El reporte ya quedó sin esta foto, porque antes se descartó. Si hace '
    'falta, avisá a tu supervisor.';

void main() {
  late SyncRig rig;
  late SyncStatusController controller;

  setUp(() => rig = SyncRig());
  tearDown(() => controller.dispose());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(
    WidgetTester tester,
    String code, {
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await rig.enqueueReport('r1', photos: 1);
    await rig.markDone(['r1']);
    await rig.makeInvalid('r1-f1', code);
    controller = rig.controller();
    await tester.pumpWidget(
      MaterialApp(
        theme: GustaguaTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: SyncView(controller: controller),
      ),
    );
    await settle(tester);
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('«foto_descartada»: ni «Reintentar» ni «Sacar de nuevo», y el '
      'aviso no pide sacarla', (tester) async {
    await open(tester, 'foto_descartada');

    expect(find.text(_gone), findsOneWidget);
    expect(find.text('Reintentar'), findsNothing);
    expect(find.text('Sacar de nuevo'), findsNothing);
    expect(find.text('Exportar'), findsOneWidget);
    expect(find.text('Descartar'), findsOneWidget);

    await tapVisible(tester, find.text('Descartar'));
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.textContaining('sacarla')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.textContaining('No se puede deshacer'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('«foto_descartada» al 200 %: sin desbordes', (tester) async {
    await open(tester, 'foto_descartada', scale: 2);

    expect(tester.takeException(), isNull);
  });

  testWidgets('otra foto inválida sigue con las cuatro salidas', (
    tester,
  ) async {
    await open(tester, 'tipo_no_permitido');

    for (final label in [
      'Reintentar',
      'Sacar de nuevo',
      'Exportar',
      'Descartar',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
  });

  for (final (originalStays, message) in [
    (
      true,
      'Se descartó la foto nueva. La original ya había llegado y sigue en el '
          'reporte.',
    ),
    (false, 'Se descartó Foto 1 de 1.'),
  ]) {
    testWidgets('al descartar, con la original '
        '${originalStays ? 'ya llegada' : 'sin llegar'} dice «$message»', (
      tester,
    ) async {
      rig.actions.originalStays = originalStays;
      await open(tester, 'tipo_no_permitido');

      await tapVisible(tester, find.text('Descartar'));
      await tapVisible(tester, find.widgetWithText(FilledButton, 'Descartar'));

      expect(find.text(message), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  }
}
