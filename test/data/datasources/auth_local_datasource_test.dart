// test/data/datasources/auth_local_datasource_test.dart
//
// mobile#134: ningún token queda en el box de la sesión (ni en los registros
// viejos del archivo), la migración no cierra la sesión y cerrar sesión borra
// todas las copias. Hive real; el almacenamiento seguro, en memoria.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/core/di/hive_adapters.dart';
import 'package:gpg/data/datasources/impl/auth_local_datasource_impl.dart';
import 'package:gpg/data/repositories/auth_repository_impl.dart';
import 'package:gpg/infra/auth/secure_session_storage.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../infra/auth/fake_secure_storage.dart';

const _sdkKey = 'sb-proyecto-auth-token';

class _NoAuthService extends Fake implements AuthService {}

AuthSession _session({
  String access = 'access-secreto',
  String refresh = 'refresh-secreto',
}) => AuthSession(
  accessToken: access,
  refreshToken: refresh,
  userId: 'usuario-0001',
  email: 'piletero@example.com',
  expiresAt: DateTime.now().add(const Duration(hours: 1)),
);

SessionModel _oldModel(String access) => SessionModel(
  userId: 'usuario-0001',
  email: 'piletero@example.com',
  accessToken: access,
  expiresAt: DateTime.now().add(const Duration(hours: 1)),
);

void main() {
  late Directory dir;
  late Box<SessionModel> sessionBox;
  late Box<WorkerProfileModel> profileBox;
  late Box<dynamic> configBox;
  late FakeSecureStorage secure;

  setUpAll(registerHiveAdapters);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('auth_local_');
    Hive.init(dir.path);
    sessionBox = await Hive.openBox<SessionModel>('session');
    profileBox = await Hive.openBox<WorkerProfileModel>('profile');
    configBox = await Hive.openBox<dynamic>('config');
    secure = FakeSecureStorage();
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  SecureSessionStorage sdkStorage() =>
      SecureSessionStorage(persistSessionKey: _sdkKey, secureStorage: secure);

  AuthLocalDataSourceImpl datasource() => AuthLocalDataSourceImpl(
    sessionBox: sessionBox,
    profileBox: profileBox,
    configBox: configBox,
    secureStorage: secure,
    removeSdkSession: () => sdkStorage().removePersistedSession(),
  );

  String sessionFile() =>
      String.fromCharCodes(File('${dir.path}/session.hive').readAsBytesSync());

  /// Lo que dejó la versión anterior: el access token en el box (y en el
  /// registro pisado de una renovación previa) y el refresh en el seguro.
  Future<void> previousVersionSession() async {
    await sessionBox.put('current_session', _oldModel('access-anterior'));
    await sessionBox.put('current_session', _oldModel('access-secreto'));
    secure.values['refresh_token'] = 'refresh-secreto';
    expect(sessionFile(), contains('access-secreto'));
  }

  Future<void> reopen() async {
    await Hive.close();
    sessionBox = await Hive.openBox<SessionModel>('session');
    profileBox = await Hive.openBox<WorkerProfileModel>('profile');
    configBox = await Hive.openBox<dynamic>('config');
  }

  test('guardar la sesión no escribe ningún token en el box', () async {
    final local = datasource();

    await local.saveSession(_session());

    final stored = sessionBox.get('current_session')!;
    expect(stored.accessToken, isNull);
    expect(stored.refreshToken, isNull);
    expect(sessionFile(), isNot(contains('secreto')));
    final read = (await local.getSession())!;
    expect(read.accessToken, 'access-secreto');
    expect(read.refreshToken, 'refresh-secreto');
  });

  test('migra sin cerrar la sesión y purga el archivo', () async {
    await previousVersionSession();
    await reopen();

    final session = (await datasource().getSession())!;

    expect(session.accessToken, 'access-secreto');
    expect(session.refreshToken, 'refresh-secreto');
    expect(secure.values['access_token'], 'access-secreto');
    expect(sessionBox.get('current_session')!.accessToken, isNull);
    expect(sessionFile(), isNot(contains('access-secreto')));
    expect(sessionFile(), isNot(contains('access-anterior')));
  });

  test('la app abre sin conexión con la sesión migrada', () async {
    await previousVersionSession();
    await reopen();
    final repository = AuthRepositoryImpl(
      localDataSource: datasource(),
      logger: const NullLogger(),
      authService: _NoAuthService(),
    );

    expect(await repository.isAuthenticated(), isTrue);
    expect(repository.currentUserId, 'usuario-0001');

    // Y otra vez, ya sin nada que migrar.
    await reopen();
    expect((await datasource().getSession())!.accessToken, 'access-secreto');
  });

  for (final (name, break_) in <(String, void Function(FakeSecureStorage))>[
    ('no se puede escribir', (s) => s.failing.add('write')),
    ('la escritura no queda', (s) => s.dropsWrites = true),
  ]) {
    test('si $name, sigue la sesión y reintenta al próximo arranque', () async {
      await previousVersionSession();
      break_(secure);

      expect((await datasource().getSession())!.accessToken, 'access-secreto');
      expect(sessionBox.get('current_session')!.accessToken, 'access-secreto');

      secure
        ..failing.clear()
        ..dropsWrites = false;
      await reopen();
      expect((await datasource().getSession())!.accessToken, 'access-secreto');
      expect(sessionFile(), isNot(contains('access-secreto')));
    });
  }

  test('dos operaciones sin esperar: la migración no pisa lo nuevo', () async {
    await previousVersionSession();
    final local = datasource();

    final pending = [
      local.getSession(),
      local.saveSession(_session(access: 'access-nuevo')),
    ];
    await Future.wait<Object?>(pending);

    expect((await local.getSession())!.accessToken, 'access-nuevo');
  });

  test('migrar y cerrar sesión sin esperar no la revive', () async {
    await previousVersionSession();
    final local = datasource();

    await Future.wait<Object?>([local.getSession(), local.clearAll()]);

    expect(sessionBox.isEmpty, isTrue);
    expect(secure.values, isEmpty);
  });

  test('renovar con la migración pendiente tampoco deja tokens', () async {
    await previousVersionSession();

    await datasource().saveSession(_session(access: 'access-nuevo'));

    expect(sessionFile(), isNot(contains('access-')));
    expect((await datasource().getSession())!.accessToken, 'access-nuevo');
  });

  test('cerrar sesión borra todas las copias', () async {
    SharedPreferences.setMockInitialValues({_sdkKey: 'sesion-sdk'});
    secure.values[_sdkKey] = 'sesion-sdk';
    secure.values['lus_verifier_v1'] = 'no-es-nuestro';
    await previousVersionSession();
    final local = datasource();

    await local.clearAll();

    expect(secure.values, {'lus_verifier_v1': 'no-es-nuestro'});
    expect(sessionBox.isEmpty, isTrue);
    expect(sessionFile(), isNot(contains('access-')));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_sdkKey), isNull);
    expect(local.hasStoredSession, isFalse);
  });

  test('clearSession también borra todas las copias', () async {
    await previousVersionSession();
    secure.values[_sdkKey] = 'sesion-sdk';

    await datasource().clearSession();

    expect(secure.values, isEmpty);
    expect(sessionFile(), isNot(contains('access-')));
  });

  test('si no se puede borrar una copia, intenta igual las demás', () async {
    SharedPreferences.setMockInitialValues({_sdkKey: 'sesion-sdk'});
    await datasource().saveSession(_session());
    secure.failing.add('delete');

    await expectLater(datasource().clearAll(), throwsStateError);

    expect(sessionBox.isEmpty, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_sdkKey), isNull);
  });
}
