// test/presentation/features/settings/sign_out_see_pending_test.dart
//
// El aviso de cierre de sesión manda a la pantalla «Sincronización»
// (mobile#73, decisión del orquestador del 21/12/2026).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/application/usecases/auth/request_sign_out_use_case.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/presentation/features/settings/sign_out_texts.dart';
import 'package:gpg/presentation/features/settings/widgets/sign_out_dialogs.dart';

Future<void> Function() _launch(
  WidgetTester tester, {
  required SignOutOutcome checked,
  required VoidCallback onSeePending,
}) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return () async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  // El flujo espera al piletero: no se espera acá.
                  unawaited(
                    runSignOutFlow(
                      context,
                      check: () async => checked,
                      signOut: () async => const SignedOut(),
                      onSeePending: onSeePending,
                    ),
                  );
                },
                child: const Text('cerrar'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('cerrar'));
    await tester.pumpAndSettle();
  };
}

void main() {
  testWidgets('con algo sin enviar, «Ver lo pendiente» abre Sincronización', (
    tester,
  ) async {
    var opened = 0;
    final launch = _launch(
      tester,
      checked: const SignOutBlockedByPending(
        PendingUploads(reports: 2, needAttention: 1),
      ),
      onSeePending: () => opened++,
    );
    await launch();

    expect(find.text(signOutSeePendingLabel), findsOneWidget);
    expect(
      find.textContaining('abrí «Sincronización» y tocá «Reintentar»'),
      findsOneWidget,
    );

    await tester.tap(find.text(signOutSeePendingLabel));
    await tester.pumpAndSettle();

    expect(opened, 1);
    expect(find.text(signOutBlockedTitle), findsNothing);
  });

  testWidgets('«Entendido» cierra el aviso y no abre nada', (tester) async {
    var opened = 0;
    final launch = _launch(
      tester,
      checked: const SignOutBlockedByPending(PendingUploads(reports: 1)),
      onSeePending: () => opened++,
    );
    await launch();

    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();

    expect(opened, 0);
    expect(find.text(signOutBlockedTitle), findsNothing);
  });

  testWidgets('si no se pudo saber qué queda, no ofrece ir a la pantalla', (
    tester,
  ) async {
    final launch = _launch(
      tester,
      checked: const SignOutPendingUnknown(),
      onSeePending: () {},
    );
    await launch();

    expect(find.text(signOutSeePendingLabel), findsNothing);
    expect(find.text('Entendido'), findsOneWidget);
  });

  testWidgets('si el cierre falla, tampoco ofrece ir a la pantalla', (
    tester,
  ) async {
    final launch = _launch(
      tester,
      checked: const SignOutFailed(UnexpectedFailure(message: 'x')),
      onSeePending: () {},
    );
    await launch();

    expect(find.text(signOutSeePendingLabel), findsNothing);
  });

  testWidgets('sin callback, «Ver lo pendiente» solo cierra el aviso', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => unawaited(
                runSignOutFlow(
                  context,
                  check: () async => const SignOutBlockedByPending(
                    PendingUploads(reports: 1),
                  ),
                  signOut: () async => const SignedOut(),
                ),
              ),
              child: const Text('cerrar'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('cerrar'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(signOutSeePendingLabel));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(signOutBlockedTitle), findsNothing);
  });
}
