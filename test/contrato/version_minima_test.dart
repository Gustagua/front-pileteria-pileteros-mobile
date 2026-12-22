// test/contrato/version_minima_test.dart
//
// Carril de contrato (SYNC-42): la lectura REAL de `public.app_versions` que
// hace la app (`supabaseVersionRequirementSource`) contra Postgres de Supabase
// con las migraciones de backend-supabase + PostgREST. Sin mocks de Supabase.
//
// Correr (desde el host): `bash bin/contrato.sh test/contrato/version_minima_test.dart`.
// No forma parte de `bin/check.sh` ni del CI de PR (ver README, «Carril de contrato»).
//
// Lo que prueba: que las columnas y la consulta existen en el servidor, que un
// usuario con sesión (`authenticated`) puede leer su fila, que sin sesión
// (`anon`) NO puede (por eso la mínima se consulta recién con sesión) y que la
// puerta de la app se traba o no según lo que dice el servidor.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/app_version/app_version_gate.dart';
import 'package:gpg/infra/app_version/supabase_version_requirement_source.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

late String _restUrl;
late String _jwtSecret;

/// JWT HS256 como los que valida PostgREST (mismo formato que emite Supabase Auth).
String _jwt({required String role, String? sub}) {
  String b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
  final header = b64(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})));
  final exp = DateTime.now().add(const Duration(hours: 1));
  final payload = b64(
    utf8.encode(
      jsonEncode({
        'sub': ?sub,
        'role': role,
        'aud': 'authenticated',
        'exp': exp.millisecondsSinceEpoch ~/ 1000,
      }),
    ),
  );
  final firma = Hmac(
    sha256,
    utf8.encode(_jwtSecret),
  ).convert(utf8.encode('$header.$payload'));
  return '$header.$payload.${b64(firma.bytes)}';
}

/// PostgREST sirve en la raíz; `SupabaseClient` agrega `/rest/v1`.
class _SinPrefijoRest extends http.BaseClient {
  _SinPrefijoRest(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = await request.finalize().toBytes();
    final nueva =
        http.Request(
            request.method,
            request.url.replace(
              path: request.url.path.replaceFirst('/rest/v1', ''),
            ),
          )
          ..headers.addAll(request.headers)
          ..bodyBytes = bytes;
    return _inner.send(nueva);
  }
}

SupabaseClient _clienteDe(String role, {String? sub}) => SupabaseClient(
  _restUrl,
  'contrato',
  accessToken: () async => _jwt(role: role, sub: sub),
  httpClient: _SinPrefijoRest(http.Client()),
);

// Usuario de test/contrato/fixtures.sql (piletero de la cuenta A).
const _pileteroA = '00000000-0000-0000-0000-0000000000b2';

void main() {
  late SupabaseClient piletero;
  late SupabaseClient admin;

  setUpAll(() async {
    _restUrl = Platform.environment['CONTRATO_REST_URL'] ?? '';
    _jwtSecret = Platform.environment['CONTRATO_JWT_SECRET'] ?? '';
    if (_restUrl.isEmpty || _jwtSecret.isEmpty) {
      fail(
        'Faltan CONTRATO_REST_URL y CONTRATO_JWT_SECRET: este test corre '
        'con `bash bin/contrato.sh` (ver README, «Carril de contrato»).',
      );
    }
    final cliente = http.Client();
    final limite = DateTime.now().add(const Duration(seconds: 90));
    while (true) {
      try {
        await cliente.get(Uri.parse(_restUrl));
        break;
      } catch (_) {
        if (DateTime.now().isAfter(limite)) {
          fail('PostgREST no respondió en $_restUrl');
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    cliente.close();
    piletero = _clienteDe('authenticated', sub: _pileteroA);
    admin = _clienteDe('service_role');
  });

  VersionRequirementSourceFactory fuente(
    SupabaseClient cliente, {
    String platform = 'android',
  }) =>
      () => supabaseVersionRequirementSource(
        client: () => cliente,
        appCode: 'gpg',
        platform: platform,
      );

  test('un piletero con sesión lee la fila de su plataforma', () async {
    final r = await fuente(piletero)()();
    // La migración inicial deja gpg/android con mínima 1.0.0.
    expect(r, isNotNull);
    expect(r!.minVersion, '1.0.0');
  });

  test('una plataforma sin fila no es un requisito', () async {
    expect(await fuente(piletero, platform: 'web-que-no-existe')()(), isNull);
  });

  test('sin sesión (anon) el servidor no deja leer', () async {
    final anon = _clienteDe('anon');
    expect(fuente(anon)()(), throwsA(isA<PostgrestException>()));
  });

  test(
    'la puerta bloquea con una mínima mayor y deja pasar con la vigente',
    () async {
      await admin
          .from('app_versions')
          .update({
            'min_version': '99.0.0',
            'update_url': 'https://play.google.com/store/apps/details?id=gpg',
          })
          .eq('app_code', 'gpg')
          .eq('platform', 'ios');
      try {
        final bloqueada = AppVersionGate(
          installedVersion: () async => '2.1.5',
          source: fuente(piletero, platform: 'ios')(),
        );
        await bloqueada.check();
        expect(bloqueada.isUpdateRequired, isTrue);
        expect(
          bloqueada.requirement!.updateUrl,
          Uri.parse('https://play.google.com/store/apps/details?id=gpg'),
        );

        final libre = AppVersionGate(
          installedVersion: () async => '99.0.0',
          source: fuente(piletero, platform: 'ios')(),
        );
        await libre.check();
        expect(libre.isUpdateRequired, isFalse);
      } finally {
        await admin
            .from('app_versions')
            .update({'min_version': '1.0.0', 'update_url': null})
            .eq('app_code', 'gpg')
            .eq('platform', 'ios');
      }
    },
  );
}

typedef VersionRequirementSourceFactory = VersionRequirementSource Function();
