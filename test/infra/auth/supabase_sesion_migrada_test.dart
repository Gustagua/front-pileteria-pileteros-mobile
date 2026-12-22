// test/infra/auth/supabase_sesion_migrada_test.dart
//
// mobile#134 con el SDK real: actualizar la app no cierra la sesión, sin red
// también abre, y cerrar sesión borra todas las copias.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/auth/secure_session_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fake_secure_storage.dart';

const _url = 'https://proyecto.supabase.co';

String _jwt() {
  String part(Map<String, Object> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final exp =
      DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
      1000;
  return '${part({'alg': 'HS256'})}.${part({'sub': 'u1', 'exp': exp})}.firma';
}

String _session() => jsonEncode({
  'access_token': _jwt(),
  'refresh_token': 'refresh-secreto',
  'token_type': 'bearer',
  'expires_in': 3600,
  'user': {
    'id': 'u1',
    'aud': 'authenticated',
    'app_metadata': <String, Object>{},
    'user_metadata': <String, Object>{},
    'created_at': '2026-01-01T00:00:00Z',
  },
});

Future<void> _initialize({LocalStorage? storage}) => Supabase.initialize(
  url: _url,
  publishableKey: 'anon',
  // Sin señal: todo pedido falla.
  httpClient: MockClient(
    (http.Request _) async => throw const SocketException('sin red'),
  ),
  authOptions: FlutterAuthClientOptions(
    localStorage: storage,
    detectSessionInUri: false,
  ),
  debug: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final key = SecureSessionStorage.keyForUrl(_url);
  late FakeSecureStorage secure;

  setUp(() => secure = FakeSecureStorage());

  SecureSessionStorage storage() =>
      SecureSessionStorage.forUrl(_url, secureStorage: secure);

  Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

  tearDown(() => Supabase.instance.dispose());

  test('la clave es la que usaba el SDK sin almacenamiento propio', () async {
    SharedPreferences.setMockInitialValues({key: _session()});

    await _initialize();

    expect(Supabase.instance.client.auth.currentUser?.id, 'u1');
  });

  test(
    'actualizar migra sin cerrar la sesión, sin red, y sigue tras reiniciar',
    () async {
      SharedPreferences.setMockInitialValues({key: _session()});

      await _initialize(storage: storage());
      expect(Supabase.instance.client.auth.currentUser?.id, 'u1');
      expect((await prefs()).getKeys(), isNot(contains(key)));
      expect(secure.values[key], contains('refresh-secreto'));

      await Supabase.instance.dispose();
      await _initialize(storage: storage());
      expect(Supabase.instance.client.auth.currentUser?.id, 'u1');
      expect((await prefs()).getKeys(), isNot(contains(key)));
    },
  );

  test('cerrar sesión borra todas las copias', () async {
    SharedPreferences.setMockInitialValues({key: _session()});
    final session = storage();
    await _initialize(storage: session);

    await Supabase.instance.client.auth.signOut().catchError((Object _) {});
    await session.removePersistedSession();

    expect(secure.values, isEmpty);
    expect((await prefs()).getKeys(), isNot(contains(key)));
  });
}
