// test/data/repositories/auth_repository_offline_test.dart
//
// SYNC-06 (D-30, test T-24): la falta de red no cierra la sesión. Solo un
// rechazo explícito del servidor la cierra y borra las credenciales locales.
//
// Camino 1: «Reintentar» del banner sin señal (`refreshSilently`).
// Camino 2: abrir la app sin señal más de una hora después del login
//           (`getCurrentUser` con la copia local vencida).

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/auth_datasource.dart';
import 'package:gpg/data/repositories/auth_repository_impl.dart';
import 'package:gpg/domain/repositories/auth_repository.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/worker_auth_storage.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class FakeAuthService extends Fake implements AuthService {
  FakeAuthService(this.onRefresh);
  final Future<AuthSession?> Function() onRefresh;
  int calls = 0;

  @override
  Future<AuthSession?> refreshSilently() {
    calls++;
    return onRefresh();
  }
}

class FakeRemote extends Fake implements AuthRemoteDataSource {
  FakeRemote(this.onRefresh);
  final Future<AuthSession> Function() onRefresh;
  int calls = 0;

  @override
  Future<AuthSession> refreshToken() {
    calls++;
    return onRefresh();
  }
}

class FakeLocal implements AuthLocalDataSource {
  FakeLocal({this.session, this.profile});
  AuthSession? session;
  WorkerProfile? profile;
  bool cleared = false;

  @override
  Future<void> saveSession(AuthSession s) async => session = s;
  @override
  Future<AuthSession?> getSession() async => session;
  @override
  Future<void> clearSession() async => session = null;
  @override
  Future<void> saveProfile(WorkerProfile p) async => profile = p;
  @override
  Future<WorkerProfile?> getProfile() async => profile;
  @override
  Future<void> saveRoles(List<Role> roles) async {}
  @override
  Future<List<Role>> getRoles() async => const [];
  @override
  Future<void> saveCuentas(List<String> cuentaIds) async {}
  @override
  Future<List<String>> getCuentas() async => const [];
  @override
  Future<void> clearAll() async {
    cleared = true;
    session = null;
    profile = null;
  }
}

AuthSession _expiredSession() => AuthSession(
  accessToken: 'viejo',
  refreshToken: 'refresh',
  userId: 'user-00000001',
  email: 'p@gustagua.test',
  expiresAt: DateTime.now().subtract(const Duration(hours: 2)),
);

WorkerProfile _profile() => WorkerProfile(
  id: 'user-00000001',
  nombre: 'Pablo',
  activo: true,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

void main() {
  late Directory tmp;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('auth_offline_test_');
    Hive.init('${tmp.path}/hive');
  });

  tearDownAll(() async {
    await WorkerAuthStorage.close();
    await Hive.close();
    await tmp.delete(recursive: true);
  });

  AuthRepositoryImpl repo({
    required FakeLocal local,
    FakeRemote? remote,
    FakeAuthService? authService,
  }) {
    return AuthRepositoryImpl(
      localDataSource: local,
      logger: const NullLogger(),
      remoteDataSource: remote,
      authService: authService ?? FakeAuthService(() async => null),
      workerTokenClient: WorkerTokenClient(
        supabaseUrl: 'http://localhost:54321',
        anonKey: 'anon',
      ),
    );
  }

  group('Camino 1: «Reintentar» del banner sin señal (refreshSilently)', () {
    final offlineErrors = <String, Object>{
      'AuthRetryableFetchException (el SDK sin red)':
          sb.AuthRetryableFetchException(message: 'SocketException: sin red'),
      'AuthRetryableFetchException 503': sb.AuthRetryableFetchException(
        message: 'caído',
        statusCode: '503',
      ),
      'AuthUnknownException (respuesta que no es del servidor)':
          sb.AuthUnknownException(
            message: 'Failed to decode error response',
            originalError: const FormatException('html'),
          ),
    };

    for (final entry in offlineErrors.entries) {
      test(
        '${entry.key}: queda unsynced, no cierra la sesión ni borra nada',
        () async {
          final local = FakeLocal(
            session: _expiredSession(),
            profile: _profile(),
          );
          final repository = repo(
            local: local,
            authService: FakeAuthService(() async => throw entry.value),
          );
          final states = <AuthState>[];
          repository.watchSyncState().listen(states.add);

          final ok = await repository.refreshSilently();
          await Future<void>.delayed(Duration.zero);

          expect(ok, isFalse);
          expect(repository.syncState, AuthState.unsynced);
          expect(states, isNot(contains(AuthState.signedOut)));
          expect(local.cleared, isFalse);
          expect(local.session, isNotNull);
          expect(local.profile, isNotNull);
        },
      );
    }

    test(
      'un error de red que no es del SDK (SocketException) tampoco cierra',
      () async {
        final local = FakeLocal(
          session: _expiredSession(),
          profile: _profile(),
        );
        final repository = repo(
          local: local,
          authService: FakeAuthService(
            () async => throw const SocketException('sin red'),
          ),
        );

        expect(await repository.refreshSilently(), isFalse);

        expect(repository.syncState, AuthState.unsynced);
        expect(local.cleared, isFalse);
      },
    );

    test(
      'control: el servidor rechaza la sesión → sí cierra y borra',
      () async {
        final local = FakeLocal(
          session: _expiredSession(),
          profile: _profile(),
        );
        final repository = repo(
          local: local,
          authService: FakeAuthService(
            () async => throw const sb.AuthApiException(
              'Invalid Refresh Token: Already Used',
              statusCode: '400',
              code: 'refresh_token_already_used',
            ),
          ),
        );

        expect(await repository.refreshSilently(), isFalse);

        expect(repository.syncState, AuthState.signedOut);
        expect(local.cleared, isTrue);
      },
    );
  });

  group('Camino 2: abrir la app sin señal con la copia local vencida', () {
    test(
      'sin red devuelve al usuario local y no borra la sesión (T-24)',
      () async {
        final local = FakeLocal(
          session: _expiredSession(),
          profile: _profile(),
        );
        final remote = FakeRemote(
          () async => throw sb.AuthRetryableFetchException(
            message: 'SocketException: Failed host lookup',
          ),
        );
        final repository = repo(local: local, remote: remote);
        final authEvents = <AuthUser?>[];
        repository.watchAuthState().listen(authEvents.add);

        final result = await repository.getCurrentUser();
        await Future<void>.delayed(Duration.zero);

        expect(remote.calls, 1);
        expect(result.isSuccess, isTrue);
        expect(result.value, isNotNull);
        expect(result.value!.id, 'user-00000001');
        expect(local.cleared, isFalse);
        expect(local.session, isNotNull);
        expect(local.profile, isNotNull);
        // No se notificó «sin usuario»: la app no vuelve al login.
        expect(authEvents, isEmpty);
        expect(repository.syncState, AuthState.unsynced);
      },
    );

    test('un timeout o un SocketException tampoco borran la sesión', () async {
      for (final error in <Object>[
        TimeoutException('lento'),
        const SocketException('sin red'),
      ]) {
        final local = FakeLocal(
          session: _expiredSession(),
          profile: _profile(),
        );
        final repository = repo(
          local: local,
          remote: FakeRemote(() async => throw error),
        );

        final result = await repository.getCurrentUser();

        expect(result.value, isNotNull, reason: '$error');
        expect(local.cleared, isFalse, reason: '$error');
      }
    });

    test(
      'control: el servidor rechaza la renovación → sí borra y devuelve null',
      () async {
        final local = FakeLocal(
          session: _expiredSession(),
          profile: _profile(),
        );
        final remote = FakeRemote(
          () async => throw const sb.AuthApiException(
            'Invalid Refresh Token: Refresh Token Not Found',
            statusCode: '400',
            code: 'refresh_token_not_found',
          ),
        );
        final repository = repo(local: local, remote: remote);

        final result = await repository.getCurrentUser();

        expect(result.isSuccess, isTrue);
        expect(result.value, isNull);
        expect(local.cleared, isTrue);
      },
    );

    test(
      'con red, la renovación guarda la sesión nueva y devuelve al usuario',
      () async {
        final local = FakeLocal(
          session: _expiredSession(),
          profile: _profile(),
        );
        final remote = FakeRemote(
          () async => AuthSession(
            accessToken: 'nuevo',
            refreshToken: 'refresh2',
            userId: 'user-00000001',
            email: 'p@gustagua.test',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        );
        final repository = repo(local: local, remote: remote);

        final result = await repository.getCurrentUser();

        expect(result.value, isNotNull);
        expect(local.session!.accessToken, 'nuevo');
        expect(local.cleared, isFalse);
      },
    );
  });
}
