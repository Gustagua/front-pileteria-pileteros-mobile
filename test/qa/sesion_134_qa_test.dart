// test/qa/sesion_134_qa_test.dart
//
// QA de mobile#134: el arranque entero de una actualización (box, almacenamiento
// seguro y SDK real juntos), en los casos que las pruebas por pieza no cruzan:
// sin señal y con la sesión ya vencida, y una copia del teléfono restaurada (la
// sesión queda afuera de la copia y el box no).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/core/di/hive_adapters.dart';
import 'package:gpg/data/datasources/auth_remote_datasource_impl.dart';
import 'package:gpg/data/datasources/impl/auth_local_datasource_impl.dart';
import 'package:gpg/data/repositories/auth_repository_impl.dart';
import 'package:gpg/infra/auth/secure_session_storage.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../infra/auth/fake_secure_storage.dart';

const _url = 'https://proyecto.supabase.co';
const _userId = 'usuario-0001';

class _NoAuthService extends Fake implements AuthService {}

String _jwt(DateTime expiresAt) {
  String part(Map<String, Object> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final exp = expiresAt.millisecondsSinceEpoch ~/ 1000;
  return '${part({'alg': 'HS256'})}.${part({'sub': _userId, 'exp': exp})}.firma';
}

String _sdkSession(String accessToken) => jsonEncode({
  'access_token': accessToken,
  'refresh_token': 'refresh-secreto',
  'token_type': 'bearer',
  'expires_in': 3600,
  'user': {
    'id': _userId,
    'aud': 'authenticated',
    'app_metadata': <String, Object>{},
    'user_metadata': <String, Object>{},
    'created_at': '2026-01-01T00:00:00Z',
  },
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sdkKey = SecureSessionStorage.keyForUrl(_url);
  late Directory dir;
  late Box<SessionModel> sessionBox;
  late Box<WorkerProfileModel> profileBox;
  late Box<dynamic> configBox;
  late FakeSecureStorage secure;

  setUpAll(registerHiveAdapters);

  Future<void> openBoxes() async {
    sessionBox = await Hive.openBox<SessionModel>('session');
    profileBox = await Hive.openBox<WorkerProfileModel>('profile');
    configBox = await Hive.openBox<dynamic>('config');
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('qa_sesion_134_');
    Hive.init(dir.path);
    await openBoxes();
    secure = FakeSecureStorage();
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  SecureSessionStorage sdkStorage() =>
      SecureSessionStorage.forUrl(_url, secureStorage: secure);

  AuthLocalDataSourceImpl datasource() => AuthLocalDataSourceImpl(
    sessionBox: sessionBox,
    profileBox: profileBox,
    configBox: configBox,
    secureStorage: secure,
    removeSdkSession: () => sdkStorage().removePersistedSession(),
  );

  String sessionFile() =>
      String.fromCharCodes(File('${dir.path}/session.hive').readAsBytesSync());

  Future<void> saveProfile() => datasource().saveProfile(
    WorkerProfile(
      id: _userId,
      email: 'piletero@example.com',
      nombre: 'Ana',
      apellido: 'Pérez',
      activo: true,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  );

  /// El mismo orden del arranque de la app: primero la sesión huérfana, después
  /// el SDK. Sin señal: todo pedido falla.
  Future<AuthRepositoryImpl> startOffline() async {
    final local = datasource();
    final storage = sdkStorage();
    await storage.discardOrphan(isAppSignedIn: local.hasStoredSession);
    await Supabase.initialize(
      url: _url,
      publishableKey: 'anon',
      httpClient: MockClient(
        (http.Request _) async => throw const SocketException('sin red'),
      ),
      authOptions: FlutterAuthClientOptions(
        localStorage: storage,
        detectSessionInUri: false,
      ),
      debug: false,
    );
    return AuthRepositoryImpl(
      localDataSource: local,
      remoteDataSource: AuthRemoteDataSourceImpl(),
      logger: const NullLogger(),
      authService: _NoAuthService(),
    );
  }

  test(
    'actualizar sin señal y con la sesión vencida no pide entrar de nuevo',
    () async {
      final expired = DateTime.now().subtract(const Duration(days: 2));
      final access = _jwt(expired);
      // Lo que dejó la versión anterior.
      await saveProfile();
      await sessionBox.put(
        'current_session',
        SessionModel(
          userId: _userId,
          email: 'piletero@example.com',
          accessToken: access,
          expiresAt: expired,
        ),
      );
      secure.values['refresh_token'] = 'refresh-secreto';
      SharedPreferences.setMockInitialValues({sdkKey: _sdkSession(access)});

      for (var launch = 1; launch <= 2; launch++) {
        final repository = await startOffline();

        expect(await repository.isAuthenticated(), isTrue, reason: '$launch');
        final user = await repository.getCurrentUser();
        expect(
          user.when(success: (u) => u?.id, failure: (_) => 'falló'),
          _userId,
          reason: '$launch',
        );

        final preferences = await SharedPreferences.getInstance();
        expect(preferences.getKeys(), isNot(contains(sdkKey)));
        expect(sessionFile(), isNot(contains(access)));
        // La falta de señal no borra la sesión que se va a renovar después.
        expect(secure.values[sdkKey], contains('refresh-secreto'));
        expect(secure.values['refresh_token'], 'refresh-secreto');

        await Supabase.instance.dispose();
        await Hive.close();
        await openBoxes();
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'copia del teléfono restaurada: va al ingreso sin error y se puede entrar',
    () async {
      // La copia trae el box y no trae preferencias ni almacenamiento seguro.
      await saveProfile();
      await sessionBox.put(
        'current_session',
        SessionModel(
          userId: _userId,
          email: 'piletero@example.com',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );

      final repository = await startOffline();
      addTearDown(() => Supabase.instance.dispose());

      expect(await repository.isAuthenticated(), isFalse);
      expect(
        (await repository.getCurrentUser()).when(
          success: (u) => u?.id,
          failure: (_) => 'falló',
        ),
        isNull,
      );

      // Volver a entrar pisa la sesión incompleta.
      final local = datasource();
      await local.saveSession(
        AuthSession(
          accessToken: 'access-nuevo',
          refreshToken: 'refresh-nuevo',
          userId: _userId,
          email: 'piletero@example.com',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      expect(await repository.isAuthenticated(), isTrue);
      expect(sessionFile(), isNot(contains('access-nuevo')));
    },
  );
}
