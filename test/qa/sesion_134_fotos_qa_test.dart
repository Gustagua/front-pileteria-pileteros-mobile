// test/qa/sesion_134_fotos_qa_test.dart
//
// QA de mobile#134 sobre el merge con #137: después de actualizar, las fotos de
// un reporte (Edge Function `sign-read`) se piden con la sesión migrada, también
// si el token venció estando sin señal; al cerrar sesión ya no viaja el token.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/auth/secure_session_storage.dart';
import 'package:gpg/infra/edge_functions/sign_read_photo_url_signer.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../infra/auth/fake_secure_storage.dart';

const _url = 'https://proyecto.supabase.co';

String _jwt(DateTime expiresAt) {
  String part(Map<String, Object> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final exp = expiresAt.millisecondsSinceEpoch ~/ 1000;
  return '${part({'alg': 'HS256'})}.${part({'sub': 'u1', 'exp': exp})}.firma';
}

Map<String, Object> _session(String accessToken, String refreshToken) => {
  'access_token': accessToken,
  'refresh_token': refreshToken,
  'token_type': 'bearer',
  'expires_in': 3600,
  'user': {
    'id': 'u1',
    'aud': 'authenticated',
    'app_metadata': <String, Object>{},
    'user_metadata': <String, Object>{},
    'created_at': '2026-01-01T00:00:00Z',
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final key = SecureSessionStorage.keyForUrl(_url);
  late FakeSecureStorage secure;
  late bool isOnline;
  late String refreshedToken;
  late List<String?> photoAuthorizations;

  setUp(() {
    secure = FakeSecureStorage();
    isOnline = false;
    refreshedToken = _jwt(DateTime.now().add(const Duration(hours: 2)));
    photoAuthorizations = [];
  });

  tearDown(() => Supabase.instance.dispose());

  http.Response json(Object body, http.Request request) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  Future<http.Response> server(http.Request request) async {
    if (!isOnline) throw const SocketException('sin red');
    if (request.url.path == '/auth/v1/token') {
      return json(_session(refreshedToken, 'refresh-nuevo'), request);
    }
    if (request.url.path == '/functions/v1/sign-read') {
      photoAuthorizations.add(request.headers['Authorization']);
      return json({'url': 'https://fotos.invalid/1.jpg'}, request);
    }
    return json(<String, Object>{}, request);
  }

  Future<SecureSessionStorage> updateApp(String accessToken) async {
    SharedPreferences.setMockInitialValues({
      key: jsonEncode(_session(accessToken, 'refresh-viejo')),
    });
    final storage = SecureSessionStorage.forUrl(_url, secureStorage: secure);
    await Supabase.initialize(
      url: _url,
      publishableKey: 'anon',
      httpClient: MockClient(server),
      authOptions: FlutterAuthClientOptions(
        localStorage: storage,
        detectSessionInUri: false,
      ),
      debug: false,
    );
    return storage;
  }

  Future<void> signPhoto() => SignReadPhotoUrlSigner(
    functions: () => Supabase.instance.client.functions,
  ).sign(1);

  test('la foto se pide con el token de la sesión migrada', () async {
    final token = _jwt(DateTime.now().add(const Duration(hours: 1)));
    await updateApp(token);

    isOnline = true;
    await signPhoto();

    expect(photoAuthorizations, ['Bearer $token']);
  });

  test('con el token vencido sin señal, al volver se renueva, la foto usa el '
      'nuevo y no queda copia en claro', () async {
    await updateApp(_jwt(DateTime.now().subtract(const Duration(hours: 1))));

    isOnline = true;
    await signPhoto();

    expect(photoAuthorizations, ['Bearer $refreshedToken']);
    final preferences = await SharedPreferences.getInstance();
    await pumpEventQueue();
    expect(preferences.getKeys(), isNot(contains(key)));
    expect(secure.values[key], contains('refresh-nuevo'));
  });

  test('al cerrar sesión, el pedido de foto ya no lleva el token', () async {
    final token = _jwt(DateTime.now().add(const Duration(hours: 1)));
    final storage = await updateApp(token);
    isOnline = true;

    await Supabase.instance.client.auth.signOut();
    await storage.removePersistedSession();
    await signPhoto();

    expect(photoAuthorizations.single, isNot(contains(token)));
    expect(secure.values, isEmpty);
  });
}
