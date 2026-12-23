// test/presentation/features/sync/qa_147_decisiones_test.dart
//
// QA del PR #153 (mobile#147): casos límite y accesibilidad de las dos
// decisiones del orquestador del 23/12/2026 (foto ya descartada por el servidor
// y «Descartar» con la original ya llegada).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import 'fake_sync_engine.dart';

const _gone =
    'El reporte ya quedó sin esta foto, porque antes se descartó. Si hace '
    'falta, avisá a tu supervisor.';
const _originalStays =
    'Se descartó la foto nueva. La original ya había llegado y sigue en el '
    'reporte.';

void main() {
  late SyncRig rig;
  late SyncStatusController controller;

  setUp(() => rig = SyncRig());
  tearDown(() => controller.dispose());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(
    WidgetTester tester,
    List<String> codes, {
    double scale = 1,
    Size size = const Size(360, 800),
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await rig.enqueueReport('r1', photos: codes.length);
    await rig.markDone(['r1']);
    for (var i = 0; i < codes.length; i++) {
      await rig.makeInvalid('r1-f${i + 1}', codes[i]);
    }
    controller = rig.controller();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? GustaguaTheme.light,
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

  // La lista se arma de a poco: con letra grande la tarjeta queda más abajo.
  Future<void> tapVisible(
    WidgetTester tester,
    Finder finder, {
    bool first = false,
  }) async {
    // El aviso de la acción anterior tapa el pie de la pantalla unos segundos.
    if (find.byType(SnackBar).evaluate().isNotEmpty) {
      tester
          .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
          .removeCurrentSnackBar();
      await tester.pump();
    }
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        120,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    final target = first ? finder.first : finder;
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await settle(tester);
  }

  final confirm = find.widgetWithText(FilledButton, 'Descartar');

  for (final size in const [Size(320, 568), Size(360, 800)]) {
    testWidgets('texto al 200 % en ${size.width.toInt()} px: el diálogo de una '
        'foto ya descartada y su aviso no desbordan', (tester) async {
      await open(tester, ['foto_descartada'], scale: 2, size: size);
      await tapVisible(tester, find.text('Descartar'));
      expect(tester.takeException(), isNull);

      await tapVisible(tester, confirm);
      expect(find.text('Se descartó Foto 1 de 1.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('texto al 200 % en ${size.width.toInt()} px: el aviso de la '
        'original ya llegada no desborda', (tester) async {
      rig.actions.originalStays = true;
      await open(tester, ['tipo_no_permitido'], scale: 2, size: size);
      await tapVisible(tester, find.text('Descartar'));
      await tapVisible(tester, confirm);

      expect(find.text(_originalStays), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, theme) in [
    ('claro', () => GustaguaTheme.light),
    ('oscuro', () => GustaguaTheme.dark),
  ]) {
    testWidgets('accesibilidad en tema $name: tarjeta, diálogo y aviso', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      rig.actions.originalStays = true;
      await open(tester, [
        'foto_descartada',
        'tipo_no_permitido',
      ], theme: theme());

      Future<void> check() async {
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      }

      expect(find.text(_gone), findsOneWidget);
      await check();

      await tapVisible(tester, find.text('Descartar'), first: true);
      await check();

      await tapVisible(tester, confirm);
      expect(find.text(_originalStays), findsOneWidget);
      await check();
      semantics.dispose();
    });
  }

  testWidgets('dos fotos inválidas: descartar la ya descartada no toca a la '
      'otra, que conserva sus cuatro salidas', (tester) async {
    await open(tester, ['foto_descartada', 'tipo_no_permitido']);

    expect(find.text('Reintentar'), findsOneWidget);
    expect(find.text('Sacar de nuevo'), findsOneWidget);
    expect(find.text('Exportar'), findsNWidgets(2));

    await tapVisible(tester, find.text('Descartar'), first: true);
    await tapVisible(tester, confirm);

    expect(find.text('Se descartó Foto 1 de 2.'), findsOneWidget);
    expect(rig.actions.calls, ['discard:r1-f1']);
    expect(find.text(_gone), findsNothing);
    for (final label in [
      'Reintentar',
      'Sacar de nuevo',
      'Exportar',
      'Descartar',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('única foto ya descartada: «Exportar» funciona y al descartarla '
      'la pantalla queda sin pendientes', (tester) async {
    await open(tester, ['foto_descartada']);

    await tapVisible(tester, find.text('Exportar'));
    expect(rig.actions.calls, ['export:r1-f1']);

    await tapVisible(tester, find.text('Descartar'));
    await tapVisible(tester, confirm);

    expect(find.text('No hay nada pendiente'), findsOneWidget);
  });

  testWidgets('si «Descartar» falla, avisa, la foto sigue y el reintento dice '
      'que la original sigue en el reporte', (tester) async {
    rig.actions.originalStays = true;
    rig.actions.failNext = StateError('sin red');
    await open(tester, ['tipo_no_permitido']);

    await tapVisible(tester, find.text('Descartar'));
    await tapVisible(tester, confirm);
    expect(
      find.text('No se pudo descartar. Probá de nuevo en unos segundos.'),
      findsOneWidget,
    );
    expect(find.text(_originalStays), findsNothing);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Descartar'))
          .onPressed,
      isNotNull,
    );

    await tapVisible(tester, find.text('Descartar'));
    await tapVisible(tester, confirm);
    expect(find.text(_originalStays), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
  });
}
