// test/presentation/widgets/notification_permission_dialog_qa_test.dart
//
// QA #69 (M-37a): explicación previa al permiso de notificaciones. Texto,
// botones, accesibilidad A/AA con el tema real (claro y oscuro), tamaños y
// el flujo con NotificationPermissionPrompt (una sola vez).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/notifications/notification_permission_prompt.dart';
import 'package:gpg/presentation/widgets/notification_permission_dialog.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

class _FakeGateway implements NotificationPermissionGateway {
  bool granted = false;
  int requests = 0;
  @override
  Future<bool> isGranted() async => granted;
  @override
  Future<bool> request() async {
    requests++;
    granted = true;
    return true;
  }
}

class _FakeMemory implements NotificationPermissionMemory {
  bool asked = false;
  @override
  Future<bool> wasAsked() async => asked;
  @override
  Future<void> markAsked() async => asked = true;
}

void main() {
  bool? answer;
  late BuildContext appContext;

  Future<void> abrir(
    WidgetTester tester, {
    ThemeData? theme,
    double textScale = 1,
  }) async {
    answer = null;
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
          builder: (context) {
            appContext = context;
            return Scaffold(
              body: ElevatedButton(
                onPressed: () async => answer =
                    await showNotificationPermissionExplanation(context),
                child: const Text('abrir'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  group('textos literales y estructura', () {
    testWidgets('título, explicación y los dos botones', (tester) async {
      await abrir(tester);
      expect(find.text('Avisos del envío'), findsOneWidget);
      expect(
        find.textContaining('la app muestra un aviso fijo con el avance'),
        findsOneWidget,
      );
      // Dice qué pasa si no lo permiten y qué hacer (ajustes del teléfono).
      expect(find.textContaining('Si no lo permitís'), findsOneWidget);
      expect(find.textContaining('ajustes del teléfono'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Continuar'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Ahora no'), findsOneWidget);
    });

    testWidgets('Continuar devuelve true y cierra', (tester) async {
      await abrir(tester);
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();
      expect(answer, isTrue);
      expect(find.text('Avisos del envío'), findsNothing);
    });

    testWidgets('Ahora no devuelve false y cierra', (tester) async {
      await abrir(tester);
      await tester.tap(find.text('Ahora no'));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
      expect(find.text('Avisos del envío'), findsNothing);
    });

    testWidgets('tocar fuera no lo cierra (se decide con un botón)', (
      tester,
    ) async {
      await abrir(tester);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(find.text('Avisos del envío'), findsOneWidget);
    });

    testWidgets('Atrás del sistema cuenta como «Ahora no» y se puede '
        'reabrir', (tester) async {
      await abrir(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(answer, isFalse);
      expect(find.text('Avisos del envío'), findsNothing);
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      expect(find.text('Avisos del envío'), findsOneWidget);
    });
  });

  group('accesibilidad A/AA', () {
    for (final entry in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets('tema ${entry.key}: toque, etiquetas y contraste', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await abrir(tester, theme: entry.value);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }

    testWidgets('el título queda expuesto a lectores de pantalla', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await abrir(tester);
      expect(find.bySemanticsLabel('Avisos del envío'), findsOneWidget);
      handle.dispose();
    });
  });

  group('tamaños', () {
    for (final size in const [Size(360, 640), Size(320, 568)]) {
      testWidgets(
        'en ${size.width.toInt()}x${size.height.toInt()} y texto al 200 % se '
        'llega a los dos botones sin overflow',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await abrir(tester, textScale: 2);

          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.text('Continuar'));
          await tester.ensureVisible(find.text('Ahora no'));
          await tester.tap(find.text('Continuar'));
          await tester.pumpAndSettle();
          expect(answer, isTrue);
        },
      );
    }

    testWidgets('horizontal (640x360) con texto al 200 % no desborda', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await abrir(tester, textScale: 2);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Ahora no'));
      await tester.tap(find.text('Ahora no'));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
    });
  });

  group('con NotificationPermissionPrompt (una sola vez)', () {
    testWidgets('Ahora no: no se abre el diálogo del sistema ni se vuelve a '
        'preguntar', (tester) async {
      final gateway = _FakeGateway();
      final memory = _FakeMemory();
      final prompt = NotificationPermissionPrompt(
        gateway: gateway,
        memory: memory,
      );
      await abrir(tester);
      // El dialogo que abrió `abrir` se cierra: usamos el flujo real.
      await tester.tap(find.text('Ahora no'));
      await tester.pumpAndSettle();

      Future<bool> explain() =>
          showNotificationPermissionExplanation(appContext);

      final first = prompt.ensureAsked(explain: explain);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ahora no'));
      await tester.pumpAndSettle();
      expect(await first, NotificationPermissionOutcome.denied);
      expect(gateway.requests, 0);

      // Segunda apertura de la app: no muestra nada.
      final second = await prompt.ensureAsked(explain: explain);
      await tester.pumpAndSettle();
      expect(second, NotificationPermissionOutcome.alreadyAsked);
      expect(find.text('Avisos del envío'), findsNothing);
    });

    testWidgets('Continuar: pide el permiso del sistema una vez', (
      tester,
    ) async {
      final gateway = _FakeGateway();
      final prompt = NotificationPermissionPrompt(
        gateway: gateway,
        memory: _FakeMemory(),
      );
      await abrir(tester);
      await tester.tap(find.text('Ahora no'));
      await tester.pumpAndSettle();

      Future<bool> explain() =>
          showNotificationPermissionExplanation(appContext);
      final first = prompt.ensureAsked(explain: explain);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();
      expect(await first, NotificationPermissionOutcome.granted);
      expect(gateway.requests, 1);
    });
  });
}
