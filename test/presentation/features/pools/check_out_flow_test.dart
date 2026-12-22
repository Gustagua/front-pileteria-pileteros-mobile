// test/presentation/features/pools/check_out_flow_test.dart
//
// HU-M-08, «Salida con pendientes» (decisión de Cristian, 21/12/2026,
// mobile#90). Con borradores sin enviar el aviso ofrece «Seguir con los
// reportes» y «Borrarlos»; «Borrarlos» pasa por un segundo aviso que dice
// cuántos son y que se pierden. Nunca se registra la salida ni se confirma un
// borrado sin ese paso.
//
// Casos límite: doble toque, falla a mitad del registro (el botón vuelve a
// estar disponible), cerrar el aviso sin elegir, volver atrás y reentrar, un
// borrador y muchos, y texto ampliado al 200 %.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/pools/viewmodels/visita_viewmodel.dart';
import 'package:gpg/presentation/features/pools/views/check_out_bottom_sheet.dart';
import 'package:gpg/presentation/features/pools/widgets/check_out_steps.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import 'pools_test_support.dart';

void main() {
  late FakeVisitaRepository repository;
  late VisitaViewModel visita;
  CheckOutResult? result;

  setUp(() {
    repository = FakeVisitaRepository();
    visita = activeVisitaViewModel(repository);
    result = null;
  });

  tearDown(() => visita.dispose());

  Future<void> open(
    WidgetTester tester, {
    int drafts = 2,
    int pending = 1,
    int completed = 1,
    double textScale = 1,
    Size size = const Size(360, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<VisitaViewModel>.value(
        value: visita,
        child: MaterialApp(
          theme: GustaguaTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await CheckOutBottomSheet.show(
                      context,
                      cuentaNombre: 'Hotel Sol',
                      pendingPools: pending,
                      draftsCount: drafts,
                      completedCount: completed,
                      totalPools: completed + drafts + pending,
                    );
                  },
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final finder = find.text(text);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('con borradores', () {
    testWidgets('ofrece los dos caminos y no registra nada todavía', (
      tester,
    ) async {
      await open(tester, drafts: 3);

      expect(find.text(kCheckOutPendingTitle), findsOneWidget);
      expect(find.text('Borradores sin enviar'), findsOneWidget);
      expect(find.text(kCheckOutKeepWorking), findsOneWidget);
      expect(find.text(kCheckOutDeleteDrafts), findsOneWidget);
      // Con borradores no hay un «registrar igual» que los borre sin aviso.
      expect(find.text(kCheckOutRegisterAnyway), findsNothing);
      expect(find.text(checkOutDraftsQuestion(3)), findsOneWidget);
      expect(repository.exits, 0);
    });

    testWidgets('«Seguir con los reportes» vuelve a las piscinas y no borra', (
      tester,
    ) async {
      await open(tester);

      await tap(tester, kCheckOutKeepWorking);

      expect(result, CheckOutResult.keepWorking);
      expect(repository.exits, 0);
    });

    testWidgets('«Borrarlos» muestra cuántos son y que se pierden', (
      tester,
    ) async {
      await open(tester, drafts: 3);

      await tap(tester, kCheckOutDeleteDrafts);

      expect(find.text(kCheckOutDeleteTitle), findsOneWidget);
      expect(
        find.text('Vas a borrar 3 borradores sin enviar. Se pierden y no se '
            'pueden recuperar.'),
        findsOneWidget,
      );
      // Todavía no se resolvió nada: el aviso sigue abierto.
      expect(result, isNull);
      expect(repository.exits, 0);
    });

    testWidgets('con un solo borrador el aviso lo dice en singular', (
      tester,
    ) async {
      await open(tester, drafts: 1);

      expect(find.text(checkOutDraftsQuestion(1)), findsOneWidget);
      await tap(tester, kCheckOutDeleteDrafts);

      expect(
        find.text('Vas a borrar 1 borrador sin enviar. Se pierden y no se '
            'pueden recuperar.'),
        findsOneWidget,
      );
    });

    testWidgets('«No, volver» deja el primer aviso y se puede reentrar', (
      tester,
    ) async {
      await open(tester);

      await tap(tester, kCheckOutDeleteDrafts);
      await tap(tester, kCheckOutDeleteBack);
      expect(find.text(kCheckOutPendingTitle), findsOneWidget);
      expect(find.text(kCheckOutKeepWorking), findsOneWidget);

      // Volver a entrar al aviso de borrado funciona igual.
      await tap(tester, kCheckOutDeleteDrafts);
      expect(find.text(kCheckOutDeleteTitle), findsOneWidget);
      expect(repository.exits, 0);
    });

    testWidgets('confirmar el aviso lleva al formulario y registra la salida', (
      tester,
    ) async {
      await open(tester);

      await tap(tester, kCheckOutDeleteDrafts);
      await tap(tester, kCheckOutDeleteConfirm);
      expect(find.text('Registrar Salida'), findsOneWidget);
      expect(repository.exits, 0, reason: 'recién se registra al confirmar');

      await tap(tester, 'Confirmar Salida');

      expect(repository.exits, 1);
      expect(result, CheckOutResult.registered);
    });

    testWidgets('cerrar el aviso sin elegir no registra ni borra nada', (
      tester,
    ) async {
      await open(tester);

      // Toque fuera del aviso.
      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();

      expect(result, CheckOutResult.cancelled);
      expect(repository.exits, 0);
    });

    testWidgets('cerrar el segundo aviso sin confirmar tampoco registra', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, kCheckOutDeleteDrafts);

      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();

      expect(result, CheckOutResult.cancelled);
      expect(repository.exits, 0);
    });

    testWidgets('doble toque en «Borrarlos» no se pisa', (tester) async {
      await open(tester);

      final finder = find.text(kCheckOutDeleteDrafts);
      await tester.tap(finder);
      await tester.tap(finder, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text(kCheckOutDeleteTitle), findsOneWidget);
      expect(result, isNull);
    });
  });

  group('sin borradores', () {
    testWidgets('queda el aviso de siempre con piscinas sin iniciar', (
      tester,
    ) async {
      await open(tester, drafts: 0, pending: 2);

      expect(find.text(kCheckOutPendingTitle), findsOneWidget);
      expect(find.text(kCheckOutRegisterAnyway), findsOneWidget);
      expect(find.text(kCheckOutBackToPools), findsOneWidget);
      expect(find.text(kCheckOutDeleteDrafts), findsNothing);
      expect(find.text(kCheckOutKeepWorking), findsNothing);
    });

    testWidgets('«Sí, registrar salida» va al formulario', (tester) async {
      await open(tester, drafts: 0, pending: 2);

      await tap(tester, kCheckOutRegisterAnyway);

      expect(find.text('Registrar Salida'), findsOneWidget);
    });

    testWidgets('sin pendientes ni borradores va directo al formulario', (
      tester,
    ) async {
      await open(tester, drafts: 0, pending: 0, completed: 2);

      expect(find.text(kCheckOutPendingTitle), findsNothing);
      expect(find.text('Registrar Salida'), findsOneWidget);
    });
  });

  group('registrar la salida', () {
    Future<void> toForm(WidgetTester tester) async {
      await open(tester);
      await tap(tester, kCheckOutDeleteDrafts);
      await tap(tester, kCheckOutDeleteConfirm);
    }

    testWidgets('doble toque en «Confirmar Salida» registra una sola vez', (
      tester,
    ) async {
      await toForm(tester);
      final gate = Completer<void>();
      repository.gate = gate;

      final button = find.text('Confirmar Salida');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      // Dos toques antes de que la pantalla se redibuje.
      await tester.tap(button);
      await tester.tap(button, warnIfMissed: false);
      await tester.pump();
      expect(find.text('Registrando...'), findsOneWidget);

      expect(repository.exits, 1);

      gate.complete();
      await tester.pumpAndSettle();
      expect(repository.exits, 1);
      expect(result, CheckOutResult.registered);
    });

    testWidgets('si falla a mitad, el botón vuelve a estar disponible', (
      tester,
    ) async {
      await toForm(tester);
      repository.failNext = StateError('sin disco');

      await tap(tester, 'Confirmar Salida');

      // No se cerró, no figura como registrada y el botón se puede tocar.
      expect(result, isNull);
      expect(find.text('Registrando...'), findsNothing);
      expect(find.text('Confirmar Salida'), findsOneWidget);
      expect(find.textContaining('Error al registrar salida'), findsOneWidget);

      await tap(tester, 'Confirmar Salida');

      expect(repository.exits, 2);
      expect(result, CheckOutResult.registered);
    });

    testWidgets('«Cancelar» en el formulario no registra ni vuelve a las piscinas', (
      tester,
    ) async {
      await toForm(tester);

      await tap(tester, 'Cancelar');

      expect(result, CheckOutResult.cancelled);
      expect(repository.exits, 0);
    });
  });

  group('texto ampliado al 200 %', () {
    for (final entry in <String, Future<void> Function(WidgetTester)>{
      'primer aviso con borradores': (t) async {},
      'aviso de borrado': (t) => tap(t, kCheckOutDeleteDrafts),
    }.entries) {
      testWidgets('${entry.key}: nada desborda y los botones se alcanzan', (
        tester,
      ) async {
        await open(
          tester,
          drafts: 12,
          pending: 30,
          completed: 5,
          textScale: 2,
          size: const Size(320, 568),
        );
        await entry.value(tester);

        expect(tester.takeException(), isNull);
        final scrollable = find.byType(SingleChildScrollView);
        expect(scrollable, findsWidgets);
        final label = entry.key == 'aviso de borrado'
            ? kCheckOutDeleteConfirm
            : kCheckOutKeepWorking;
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
      });
    }
  });
}
