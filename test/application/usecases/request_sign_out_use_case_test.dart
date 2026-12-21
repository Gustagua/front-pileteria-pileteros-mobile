// test/application/usecases/request_sign_out_use_case_test.dart
//
// SYNC-27 (D-13, decisión de Cristian 18/12/2026, P-06): no se puede cerrar
// sesión mientras haya reportes o fotos sin enviar, y el token de
// notificaciones se da de baja ANTES de cerrar la sesión.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/application/usecases/auth/request_sign_out_use_case.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/auth_repository.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/domain/services/push_token_unregistrar.dart';

class _FakeAuth extends Fake implements AuthRepository {
  _FakeAuth(this.log, {this.result = const Result.success(null)});

  final List<String> log;
  final Result<void, Failure> result;

  @override
  Future<Result<void, Failure>> signOut() async {
    log.add('signOut');
    return result;
  }
}

class _FakeReader implements PendingUploadsReader {
  _FakeReader(this.log, this.next);

  final List<String> log;
  Object next; // PendingUploads o un error a lanzar.

  @override
  Future<PendingUploads> read() async {
    log.add('read');
    final value = next;
    if (value is PendingUploads) return value;
    throw value;
  }
}

class _FakePush implements PushTokenUnregistrar {
  _FakePush(this.log, {this.ok = true, this.throws = false});

  final List<String> log;
  final bool ok;
  final bool throws;

  @override
  Future<bool> unregister() async {
    log.add('unregister');
    if (throws) throw StateError('boom');
    return ok;
  }
}

void main() {
  late List<String> log;

  RequestSignOutUseCase build({
    Object pending = const PendingUploads(),
    bool pushOk = true,
    bool pushThrows = false,
    Result<void, Failure> signOutResult = const Result.success(null),
  }) {
    return RequestSignOutUseCase(
      authRepository: _FakeAuth(log, result: signOutResult),
      pendingUploads: _FakeReader(log, pending),
      pushTokens: _FakePush(log, ok: pushOk, throws: pushThrows),
    );
  }

  setUp(() => log = []);

  group('con algo sin enviar', () {
    test('bloquea: no da de baja el token ni cierra la sesión', () async {
      final useCase = build(
        pending: const PendingUploads(reports: 2, photos: 5),
      );

      final outcome = await useCase();

      expect(outcome, isA<SignOutBlockedByPending>());
      final blocked = outcome as SignOutBlockedByPending;
      expect(blocked.pending.reports, 2);
      expect(blocked.pending.photos, 5);
      expect(log, ['read']);
    });

    test('una sola foto pendiente también bloquea', () async {
      final useCase = build(pending: const PendingUploads(photos: 1));

      expect(await useCase(), isA<SignOutBlockedByPending>());
      expect(log, isNot(contains('signOut')));
    });

    test('check() solo pregunta: tampoco cierra', () async {
      final useCase = build(pending: const PendingUploads(reports: 1));

      expect(await useCase.check(), isA<SignOutBlockedByPending>());
      expect(log, ['read']);
    });
  });

  group('sin nada sin enviar', () {
    test('da de baja el token ANTES de cerrar la sesión', () async {
      final outcome = await build()();

      expect(outcome, isA<SignedOut>());
      expect(log, ['read', 'unregister', 'signOut']);
    });

    test('check() devuelve «se puede» sin tocar nada', () async {
      final outcome = await build().check();

      expect(outcome, isA<SignOutAllowed>());
      expect(log, ['read']);
    });

    test('si el token no se puede dar de baja (sin red) igual cierra', () async {
      final outcome = await build(pushOk: false)();

      expect(outcome, isA<SignedOut>());
      expect(log, ['read', 'unregister', 'signOut']);
    });

    test('si la baja del token lanza, igual cierra', () async {
      final outcome = await build(pushThrows: true)();

      expect(outcome, isA<SignedOut>());
      expect(log, ['read', 'unregister', 'signOut']);
    });

    test('si cerrar la sesión falla, devuelve el fallo', () async {
      final outcome = await build(
        signOutResult: const Result.failure(
          UnexpectedFailure(message: 'se rompió'),
        ),
      )();

      expect(outcome, isA<SignOutFailed>());
      expect((outcome as SignOutFailed).failure.message, 'se rompió');
    });
  });

  group('ante la duda se bloquea', () {
    test('si no se puede leer lo pendiente: no cierra ni da de baja', () async {
      final outcome = await build(pending: StateError('box ilegible'))();

      expect(outcome, isA<SignOutPendingUnknown>());
      expect(log, ['read']);
    });
  });

  test('cada pedido vuelve a mirar: lo que entró después también bloquea',
      () async {
    final reader = _FakeReader(log, const PendingUploads());
    final useCase = RequestSignOutUseCase(
      authRepository: _FakeAuth(log),
      pendingUploads: reader,
      pushTokens: _FakePush(log),
    );

    expect(await useCase.check(), isA<SignOutAllowed>());
    reader.next = const PendingUploads(reports: 1);

    expect(await useCase(), isA<SignOutBlockedByPending>());
    expect(log, isNot(contains('signOut')));
  });
}
