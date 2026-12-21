// test/presentation/features/settings/sign_out_flow_test.dart
//
// SYNC-27: el botón «Cerrar sesión» con pendientes. Textos, flujo completo y
// casos límite (doble toque, falla a mitad, dos pedidos seguidos).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/application/usecases/auth/request_sign_out_use_case.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/auth_repository.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/domain/services/push_token_unregistrar.dart';
import 'package:gpg/presentation/features/settings/sign_out_texts.dart';
import 'package:gpg/presentation/features/settings/viewmodels/sign_out_controller.dart';
import 'package:gpg/presentation/features/settings/widgets/sign_out_dialogs.dart';

class _Auth extends Fake implements AuthRepository {
  int signOuts = 0;
  Completer<void>? gate;
  Object? throwOnSignOut;

  @override
  Future<Result<void, Failure>> signOut() async {
    signOuts++;
    await gate?.future;
    final error = throwOnSignOut;
    if (error != null) throw error;
    return const Result.success(null);
  }
}

class _Reader implements PendingUploadsReader {
  _Reader(this.value);
  PendingUploads value;
  Completer<void>? gate;

  @override
  Future<PendingUploads> read() async {
    await gate?.future;
    return value;
  }
}

class _Push implements PushTokenUnregistrar {
  int calls = 0;
  @override
  Future<bool> unregister() async {
    calls++;
    return true;
  }
}

void main() {
  group('textos', () {
    test('dice cuántos reportes y fotos quedan', () {
      expect(
        describePending(const PendingUploads(reports: 2, photos: 5)),
        '2 reportes y 5 fotos',
      );
      expect(
        describePending(const PendingUploads(reports: 1, photos: 1)),
        '1 reporte y 1 foto',
      );
      expect(describePending(const PendingUploads(reports: 3)), '3 reportes');
      expect(describePending(const PendingUploads(photos: 1)), '1 foto');
    });

    test('dice qué hacer: conectarse para enviarlos', () {
      final body = signOutBlockedBody(
        const PendingUploads(reports: 2, photos: 5),
      );

      expect(body, contains('Tenés 2 reportes y 5 fotos sin enviar.'));
      expect(body, contains('Conectate a internet'));
    });

    test('no dice que se pierden', () {
      final body = signOutBlockedBody(const PendingUploads(reports: 1));

      expect(body.toLowerCase(), isNot(contains('perder')));
      expect(body.toLowerCase(), isNot(contains('perderán')));
    });

    test('lo que no se envía solo pide reintentar', () {
      final uno = signOutBlockedBody(
        const PendingUploads(reports: 2, needAttention: 1),
      );
      final varios = signOutBlockedBody(
        const PendingUploads(reports: 3, photos: 1, needAttention: 2),
      );

      expect(uno, contains('1 no se pudo enviar'));
      expect(varios, contains('2 no se pudieron enviar'));
      expect(varios, contains('«Reintentar»'));
    });
  });

  group('SignOutController', () {
    late _Auth auth;
    late _Reader reader;
    late _Push push;
    late SignOutController controller;

    setUp(() {
      auth = _Auth();
      reader = _Reader(const PendingUploads());
      push = _Push();
      controller = SignOutController(
        RequestSignOutUseCase(
          authRepository: auth,
          pendingUploads: reader,
          pushTokens: push,
        ),
      );
    });

    tearDown(() => controller.dispose());

    test('doble toque: el segundo pedido se ignora y cierra una sola vez',
        () async {
      auth.gate = Completer<void>();

      final first = controller.signOut();
      final second = await controller.signOut();
      expect(second, isNull);
      expect(controller.isBusy, isTrue);

      auth.gate!.complete();
      expect(await first, isA<SignedOut>());
      expect(auth.signOuts, 1);
      expect(push.calls, 1);
      expect(controller.isBusy, isFalse);
    });

    test('un check en curso tampoco deja abrir otro', () async {
      reader.gate = Completer<void>();

      final first = controller.check();
      expect(await controller.check(), isNull);

      reader.gate!.complete();
      expect(await first, isA<SignOutAllowed>());
    });

    test('si cerrar lanza, el botón se vuelve a habilitar y se puede '
        'reintentar', () async {
      auth.throwOnSignOut = StateError('se cayó');

      await expectLater(controller.signOut(), throwsStateError);
      expect(controller.isBusy, isFalse);

      auth.throwOnSignOut = null;
      expect(await controller.signOut(), isA<SignedOut>());
    });

    test('dos pedidos seguidos con pendientes: los dos bloquean, ninguno '
        'cierra', () async {
      reader.value = const PendingUploads(reports: 1);

      expect(await controller.signOut(), isA<SignOutBlockedByPending>());
      expect(await controller.signOut(), isA<SignOutBlockedByPending>());
      expect(auth.signOuts, 0);
      expect(push.calls, 0);
      expect(controller.isBusy, isFalse);
    });

    test('avisa a la pantalla al empezar y al terminar', () async {
      var notifications = 0;
      controller.addListener(() => notifications++);

      await controller.check();

      expect(notifications, 2);
    });
  });

  group('flujo en pantalla (runSignOutFlow)', () {
    late _Auth auth;
    late _Reader reader;
    late SignOutController controller;
    bool? lastResult;

    setUp(() {
      auth = _Auth();
      reader = _Reader(const PendingUploads());
      controller = SignOutController(
        RequestSignOutUseCase(
          authRepository: auth,
          pendingUploads: reader,
          pushTokens: _Push(),
        ),
      );
      lastResult = null;
    });

    tearDown(() => controller.dispose());

    Future<void> pumpButton(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => FilledButton(
                    onPressed: controller.isBusy
                        ? null
                        : () async {
                            lastResult = await runSignOutFlow(
                              context,
                              check: controller.check,
                              signOut: controller.signOut,
                            );
                          },
                    child: const Text('Salir'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('con pendientes: avisa cuántos quedan y no cierra nada',
        (tester) async {
      reader.value = const PendingUploads(reports: 2, photos: 5);
      await pumpButton(tester);

      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();

      expect(find.text(signOutBlockedTitle), findsOneWidget);
      expect(find.textContaining('2 reportes y 5 fotos'), findsOneWidget);
      expect(find.textContaining('Conectate a internet'), findsOneWidget);
      expect(find.textContaining('Se perderán'), findsNothing);
      // Un solo botón: no hay forma de seguir.
      expect(find.text('Entendido'), findsOneWidget);
      expect(find.text('Cerrar Sesión'), findsNothing);

      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();

      expect(lastResult, isFalse);
      expect(auth.signOuts, 0);
      expect(controller.isBusy, isFalse);
    });

    testWidgets('con el texto ampliado al 200 % el aviso se puede leer entero',
        (tester) async {
      reader.value = const PendingUploads(
        reports: 12,
        photos: 48,
        needAttention: 3,
      );
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpButton(tester);

      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Entendido'), findsOneWidget);
      expect(find.textContaining('12 reportes y 48 fotos'), findsOneWidget);
    });

    testWidgets('sin pendientes: pide confirmar y cierra', (tester) async {
      await pumpButton(tester);

      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      expect(find.text(signOutConfirmBody), findsOneWidget);
      expect(auth.signOuts, 0, reason: 'todavía no confirmó');

      await tester.tap(find.text('Cerrar Sesión'));
      await tester.pumpAndSettle();

      expect(lastResult, isTrue);
      expect(auth.signOuts, 1);
    });

    testWidgets('cancelar la confirmación no cierra', (tester) async {
      await pumpButton(tester);

      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(lastResult, isFalse);
      expect(auth.signOuts, 0);
    });

    testWidgets('si entra un reporte mientras se confirma, al cerrar se '
        'bloquea', (tester) async {
      await pumpButton(tester);

      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      reader.value = const PendingUploads(reports: 1);
      await tester.tap(find.text('Cerrar Sesión'));
      await tester.pumpAndSettle();

      expect(find.text(signOutBlockedTitle), findsOneWidget);
      expect(find.textContaining('1 reporte sin enviar'), findsOneWidget);
      expect(auth.signOuts, 0);
      expect(lastResult, isNull, reason: 'el aviso sigue abierto');

      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(lastResult, isFalse);
    });

    testWidgets('si no se puede leer lo pendiente, se bloquea y lo dice',
        (tester) async {
      reader.value = const PendingUploads();
      final failing = SignOutController(
        RequestSignOutUseCase(
          authRepository: auth,
          pendingUploads: _ThrowingReader(),
          pushTokens: _Push(),
        ),
      );
      addTearDown(failing.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => runSignOutFlow(
                context,
                check: failing.check,
                signOut: failing.signOut,
              ),
              child: const Text('Salir'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();

      expect(find.text(signOutBlockedTitle), findsOneWidget);
      expect(find.text(signOutUnknownBody), findsOneWidget);
      expect(auth.signOuts, 0);
    });

    testWidgets('si la sesión no se pudo cerrar, lo dice y el botón queda '
        'habilitado', (tester) async {
      final failingAuth = _FailingAuth();
      final c = SignOutController(
        RequestSignOutUseCase(
          authRepository: failingAuth,
          pendingUploads: reader,
          pushTokens: _Push(),
        ),
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ListenableBuilder(
              listenable: c,
              builder: (context, _) => TextButton(
                onPressed: c.isBusy
                    ? null
                    : () => runSignOutFlow(
                        context,
                        check: c.check,
                        signOut: c.signOut,
                      ),
                child: const Text('Salir'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cerrar Sesión'));
      await tester.pumpAndSettle();

      expect(find.text(signOutFailedBody), findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(c.isBusy, isFalse);
      expect(
        tester.widget<TextButton>(find.byType(TextButton)).onPressed,
        isNotNull,
      );
    });
  });
}

class _ThrowingReader implements PendingUploadsReader {
  @override
  Future<PendingUploads> read() async => throw StateError('box ilegible');
}

class _FailingAuth extends Fake implements AuthRepository {
  @override
  Future<Result<void, Failure>> signOut() async =>
      const Result.failure(UnexpectedFailure(message: 'x'));
}
