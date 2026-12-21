// test/presentation/features/sync/qa_sincronizar_ahora_vista_test.dart
//
// QA de «Sincronizar ahora» y la cuenta «Próximo intento en N s»
// (front-pileteria-pileteros-mobile#94), a nivel de la pantalla completa
// «Sincronización»: el botón durante el 429, doble toque, falla a mitad,
// cambio de aviso con la cuenta en marcha, tamaños, texto al 200 %, contraste
// en tema claro y oscuro y lector de pantalla.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import 'fake_sync_engine.dart';

void main() {
  late SyncRig rig;
  late SyncStatusController controller;

  setUp(() => rig = SyncRig());
  tearDown(() => controller.dispose());

  Widget app(Widget home, {double textScale = 1, ThemeData? theme}) =>
      MaterialApp(
        theme: theme ?? GustaguaTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      );

  void screen(WidgetTester tester, {double width = 360, double height = 800}) {
    tester.view.physicalSize = Size(width * 3, height * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    double width = 360,
    double textScale = 1,
    ThemeData? theme,
  }) async {
    screen(tester, width: width);
    controller = rig.controller();
    await tester.pumpWidget(
      app(
        SyncView(controller: controller),
        textScale: textScale,
        theme: theme,
      ),
    );
    await settle(tester);
  }

  /// El motor avisó que el servidor pidió esperar [seconds] segundos.
  void throttled(int seconds, {int pending = 1}) => rig.publish(
    SyncProgress(
      phase: SyncPhase.waiting,
      pendingJobs: pending,
      waitingUntil: DateTime.now().add(Duration(seconds: seconds)),
    ),
  );

  final waitingText = RegExp(r'Próximo intento en \d+ s');

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );

  bool enabled(WidgetTester tester, Finder f) =>
      tester.widget<ButtonStyleButton>(f.first).onPressed != null;

  group('el botón durante la espera de un 429', () {
    testWidgets('la pantalla dice cuánto falta y el botón queda a mano', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      throttled(30);
      await open(tester);

      expect(find.textContaining(waitingText), findsOneWidget);
      expect(find.text('Sincronizar ahora'), findsOneWidget);
      expect(enabled(tester, button('Sincronizar ahora')), isTrue);
    });

    testWidgets('tocarlo pide un ciclo, vuelve a habilitarse y la cuenta '
        'sigue a la vista', (tester) async {
      await rig.enqueueReport('r1');
      throttled(30);
      await open(tester);
      final gate = Completer<void>();
      rig.actions.gate = gate;

      await tester.tap(button('Sincronizar ahora'));
      await tester.pump();
      expect(find.text('Sincronizando…'), findsOneWidget);
      expect(enabled(tester, button('Sincronizando…')), isFalse);
      gate.complete();
      await settle(tester);

      expect(rig.actions.calls, ['syncNow']);
      expect(enabled(tester, button('Sincronizar ahora')), isTrue);
      expect(find.textContaining(waitingText), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('doble toque con el ciclo en curso: un solo pedido', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      throttled(30);
      await open(tester);
      final gate = Completer<void>();
      rig.actions.gate = gate;

      await tester.tap(button('Sincronizar ahora'));
      await tester.pump();
      await tester.tap(button('Sincronizando…'), warnIfMissed: false);
      await tester.pump();
      gate.complete();
      await settle(tester);

      expect(rig.actions.calls, ['syncNow']);
      expect(enabled(tester, button('Sincronizar ahora')), isTrue);
    });

    testWidgets('si el pedido falla, avisa con una salida y el botón no '
        'queda trabado', (tester) async {
      await rig.enqueueReport('r1');
      throttled(30);
      await open(tester);
      rig.actions.failNext = StateError('sin disco');

      await tester.tap(button('Sincronizar ahora'));
      await settle(tester);

      expect(
        find.text('No se pudo sincronizar ahora. Probá de nuevo.'),
        findsOneWidget,
      );
      expect(enabled(tester, button('Sincronizar ahora')), isTrue);
      expect(find.textContaining(waitingText), findsOneWidget);
    });
  });

  group('la cuenta cuando cambia el aviso del motor', () {
    testWidgets('pasa a «Enviando» y no queda texto de espera ni segundero', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      throttled(30);
      await open(tester);
      expect(find.textContaining(waitingText), findsOneWidget);

      rig.publish(const SyncProgress(phase: SyncPhase.syncing, pendingJobs: 1));
      await settle(tester);
      await tester.pump(const Duration(seconds: 5));

      expect(find.textContaining('Próximo intento'), findsNothing);
      expect(find.text(kSyncWaiting), findsNothing);
    });

    testWidgets('una espera nueva más larga se refleja sin reabrir la '
        'pantalla', (tester) async {
      await rig.enqueueReport('r1');
      throttled(10);
      await open(tester);

      throttled(55);
      await settle(tester);

      final shown = tester
          .widgetList<Text>(find.textContaining(waitingText))
          .map((t) => t.data!)
          .single;
      final n = int.parse(RegExp(r'en (\d+) s').firstMatch(shown)!.group(1)!);
      expect(n, inInclusiveRange(50, 55));
    });

    testWidgets('salir de la pantalla con la cuenta en marcha no deja nada '
        'colgado', (tester) async {
      await rig.enqueueReport('r1');
      throttled(30);
      await open(tester);

      await tester.pumpWidget(app(const SizedBox()));
      await tester.pump(const Duration(seconds: 3));

      expect(tester.takeException(), isNull);
    });

    testWidgets('volver a entrar con la espera vigente la muestra de nuevo', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      throttled(40);
      await open(tester);
      await tester.pumpWidget(app(const SizedBox()));
      controller.dispose();

      controller = rig.controller();
      await tester.pumpWidget(app(SyncView(controller: controller)));
      await settle(tester);

      expect(find.textContaining(waitingText), findsOneWidget);
    });
  });

  group('tamaños y texto al 200 %', () {
    for (final width in [320.0, 360.0, 412.0]) {
      testWidgets('espera con varios reportes a $width px y texto al 200 %: '
          'sin overflow, y el botón se alcanza', (tester) async {
        await rig.enqueueReport('r1', photos: 2);
        await rig.enqueueReport('r2');
        await rig.enqueueReport('r3');
        throttled(59, pending: 4);
        await open(tester, width: width, textScale: 2);

        expect(tester.takeException(), isNull);
        expect(find.textContaining(waitingText), findsOneWidget);
        await tester.ensureVisible(button('Sincronizar ahora'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final box = tester.getRect(button('Sincronizar ahora').first);
        expect(box.height, greaterThanOrEqualTo(48));
      });
    }

    testWidgets('el texto de la cuenta entra entero en el ancho (no se corta '
        'con puntos suspensivos)', (tester) async {
      await rig.enqueueReport('r1');
      throttled(59);
      await open(tester, width: 320, textScale: 2);

      final text = tester.widget<Text>(find.textContaining(waitingText));
      expect(text.overflow, isNull);
      expect(text.maxLines, isNull);
      final box = tester.getRect(find.textContaining(waitingText));
      final screenWidth = tester.view.physicalSize.width / 3;
      expect(box.right, lessThanOrEqualTo(screenWidth));
    });
  });

  group('contraste del aviso de espera', () {
    double luminance(Color c) {
      double ch(double v) =>
          v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) * 1.0;
      return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
    }

    double ratio(Color a, Color b) {
      final la = luminance(a), lb = luminance(b);
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    for (final entry in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets(
        'tema ${entry.key}: texto del aviso sobre su fondo >= 4,5:1',
        (tester) async {
          await rig.enqueueReport('r1');
          throttled(30);
          await open(tester, theme: entry.value);

          final text = tester.widget<Text>(find.textContaining(waitingText));
          final fg = text.style!.color!;
          final bg = tester
              .widgetList<Material>(
                find.ancestor(
                  of: find.textContaining(waitingText),
                  matching: find.byType(Material),
                ),
              )
              .map((m) => m.color)
              .firstWhere((c) => c != null && c.a > 0)!;
          expect(ratio(fg, bg), greaterThanOrEqualTo(4.5));
        },
      );
    }
  });

  group('lector de pantalla', () {
    testWidgets('el aviso lleva la cuenta y no es una región viva (no se '
        'repite cada segundo)', (tester) async {
      final handle = tester.ensureSemantics();
      await rig.enqueueReport('r1');
      throttled(30);
      await open(tester);

      final node = tester.getSemantics(
        find.bySemanticsLabel(RegExp(r'Próximo intento en \d+ s')).first,
      );
      expect(node.label, contains('El servidor pidió esperar'));
      // ignore: deprecated_member_use
      expect(node.hasFlag(SemanticsFlag.isLiveRegion), isFalse);
      handle.dispose();
    });
  });

  group('hallazgos de QA', () {
    testWidgets(
      'QA #94: con un reporte inválido y un 429 a la vez, la pantalla sigue '
      'diciendo cuánto falta para el próximo intento',
      (tester) async {
        await rig.enqueueReport('r1', photos: 1);
        await rig.makeInvalid('r1', 'pileta_no_asignada');
        await rig.enqueueReport('r2');
        rig.publish(
          SyncProgress(
            phase: SyncPhase.waiting,
            pendingJobs: 1,
            invalidJobs: 1,
            waitingUntil: DateTime.now().add(const Duration(seconds: 30)),
          ),
        );
        await open(tester);

        // «Sincronizar ahora» no puede mandar r2 (429): la pantalla tiene que
        // decirlo aunque «Necesita atención» sea el estado principal.
        expect(find.textContaining(waitingText), findsOneWidget);
      },
      // QA #94: con un inválido y un 429 a la vez el indicador queda en
      // «Necesita atención» y la cuenta «Próximo intento en N s» no se ve en
      // ningún lado. Quien lo arregla saca la marca.
      skip: true,
    );
  });
}
