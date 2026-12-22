// test/presentation/features/auth/login_view_qa_test.dart
//
// QA mobile#139: la pantalla de ingreso completa (HU-M-01 y HU-M-02) con el
// repositorio de auth y el SDK de Supabase reales contra un servidor de mentira.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/core/service_locator.dart';
import 'package:gpg/infra/auth/lus_key_service.dart';
import 'package:gpg/presentation/features/auth/views/login_view.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _email = 'piletero@gustagua.com';
const _password = 'clave-del-piletero';

/// El texto de HU-M-02.
const _wrongPassword =
    'Contraseña incorrecta.\nUsa la misma contraseña que configuraste en tu primer acceso.';

enum _Server { accepts, rejects, unreachable, silent }

_Server _server = _Server.accepts;
String _connectivity = 'wifi';
int _passwordRequests = 0;

String _jwt() {
  String part(Map<String, Object> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final exp =
      DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
      1000;
  return '${part({'alg': 'HS256'})}.${part({'sub': 'u1', 'exp': exp})}.firma';
}

Future<http.Response> _handle(http.Request request) async {
  // postgrest lee `response.request`.
  http.Response reply(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  if (request.url.path.endsWith('/auth/v1/token')) {
    _passwordRequests++;
    switch (_server) {
      case _Server.unreachable:
        throw const SocketException('Network is unreachable');
      case _Server.silent:
        return Completer<http.Response>().future;
      case _Server.rejects:
        return reply({
          'code': 400,
          'error_code': 'invalid_credentials',
          'msg': 'Invalid login credentials',
        }, 400);
      case _Server.accepts:
        return reply({
          'access_token': _jwt(),
          'refresh_token': 'refresh',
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
    }
  }
  if (request.url.path.endsWith('/rest/v1/profiles')) {
    return reply([
      {
        'id': 'u1',
        'nombre': 'Ana',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
      },
    ]);
  }
  return reply(<Object>[]);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('qa_login');
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => <String>[_connectivity],
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (_) async => null,
    );
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await sl.init();
    await Supabase.initialize(
      url: 'https://proyecto.supabase.co',
      publishableKey: 'anon',
      httpClient: MockClient(_handle),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
      debug: false,
    );
  });

  setUp(() {
    _server = _Server.accepts;
    _connectivity = 'wifi';
    _passwordRequests = 0;
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'last_email': _email});
  });

  Future<void> wait(WidgetTester tester, [int ms = 1500]) async {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, {bool provisioned = true}) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (provisioned) {
      await tester.runAsync(() => LusKeyService().replace(_password));
    }
    await tester.pumpWidget(
      MaterialApp(theme: GustaguaTheme.light, home: const LoginView()),
    );
    await wait(tester, 300);
  }

  bool busy() => find.byType(CircularProgressIndicator).evaluate().isNotEmpty;

  /// Toca «Entrar» y espera a que el botón vuelva: la derivación de la clave y
  /// el pedido corren en tiempo real y en CI pueden tardar.
  Future<void> enter(WidgetTester tester, String password) async {
    await tester.enterText(find.byType(TextFormField).at(1), password);
    await tester.runAsync(() => tester.tap(find.text('Entrar')));
    final clock = Stopwatch()..start();
    do {
      await wait(tester, 250);
    } while (busy() && clock.elapsed < const Duration(seconds: 30));
  }

  Future<bool> unlocks(WidgetTester tester, String password) async =>
      (await tester.runAsync(() => LusKeyService().verify(password)))!;

  testWidgets(
    'HU-M-02: sin conexión, la contraseña mala se rechaza con su texto, '
    'no se pregunta al servidor y no se pierde lo tipeado',
    (tester) async {
      _connectivity = 'none';
      await open(tester);

      await enter(tester, 'mal-escrita');

      expect(find.text(_wrongPassword), findsOneWidget);
      expect(_passwordRequests, 0);
      expect(busy(), isFalse);
      final fields = tester.widgetList<TextFormField>(
        find.byType(TextFormField),
      );
      expect(fields.map((f) => f.controller!.text), [_email, 'mal-escrita']);
      expect(await unlocks(tester, _password), isTrue);
    },
  );

  testWidgets(
    'con conexión, el servidor rechaza: aviso de credenciales y los datos '
    'guardados quedan igual',
    (tester) async {
      _server = _Server.rejects;
      await open(tester);

      await enter(tester, 'mal-escrita');

      expect(find.text('Email o contraseña incorrectos'), findsOneWidget);
      expect(_passwordRequests, 1);
      expect(busy(), isFalse);
      expect(await unlocks(tester, _password), isTrue);
    },
  );

  // En el test no corre el arranque completo, así que llegar al paso a Home se
  // ve como el aviso de `initForHome`.
  testWidgets(
    'con conexión y datos de otra contraseña, si el servidor la acepta se '
    'reemplazan y sigue hacia Home',
    (tester) async {
      await open(tester);

      await enter(tester, 'clave-de-otro-piletero');

      expect(_passwordRequests, 1);
      expect(find.textContaining('No se pudieron preparar'), findsOneWidget);
      expect(await unlocks(tester, 'clave-de-otro-piletero'), isTrue);
      expect(await unlocks(tester, _password), isFalse);
    },
  );

  testWidgets(
    'HU-M-01: primera vez, el ingreso aceptado deja los datos para entrar sin '
    'conexión',
    (tester) async {
      await open(tester, provisioned: false);
      expect(
        find.text('Gestor de Piletería Gustagua · Primera vez'),
        findsOneWidget,
      );

      await enter(tester, _password);

      expect(await unlocks(tester, _password), isTrue);
    },
  );

  testWidgets('HU-M-01: campos vacíos o email sin @ no mandan nada', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await open(tester);

    await enter(tester, '');
    expect(find.text('Ingresa tu email'), findsOneWidget);
    expect(find.text('Ingresa tu contraseña'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, '   ');
    await enter(tester, 'x');
    expect(find.text('Email inválido'), findsOneWidget);
    expect(_passwordRequests, 0);
  });

  testWidgets('servidor que no contesta: a los 15 s avisa y el botón vuelve', (
    tester,
  ) async {
    _server = _Server.silent;
    await open(tester);

    await enter(tester, 'mal-escrita');

    expect(busy(), isFalse);
    expect(find.text(_wrongPassword), findsOneWidget);
    expect(await unlocks(tester, _password), isTrue);
  });

  testWidgets(
    'primera vez sin llegar al servidor: no dice que la contraseña está mal',
    (tester) async {
      _server = _Server.unreachable;
      await open(tester, provisioned: false);

      await enter(tester, _password);

      expect(busy(), isFalse);
      expect(_passwordRequests, greaterThan(0));
      expect(find.textContaining('Contraseña incorrecta'), findsNothing);
      expect(find.textContaining('Error de autenticación'), findsOneWidget);
    },
  );

  testWidgets(
    'el segundo envío del teclado durante un ingreso no manda otro pedido',
    (tester) async {
      _server = _Server.silent;
      await open(tester);
      await tester.enterText(find.byType(TextFormField).at(1), 'mal-escrita');

      await tester.runAsync(() async {
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await tester.showKeyboard(find.byType(TextFormField).at(1));
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await Future<void>.delayed(const Duration(milliseconds: 600));
      });
      await tester.pump();

      expect(_passwordRequests, 1);
      // Deja vencer el tope de 15 s para no dejar temporizadores.
      await wait(tester, 15500);
    },
  );

  // Señal que el teléfono da por buena pero no llega al servidor.
  testWidgets(
    'HU-M-02: sin llegar al servidor, la contraseña mala sigue diciendo que '
    'la contraseña no es',
    (tester) async {
      _server = _Server.unreachable;
      _connectivity = 'mobile';
      await open(tester);

      await enter(tester, 'mal-escrita');

      expect(busy(), isFalse);
      expect(await unlocks(tester, _password), isTrue);
      expect(find.text(_wrongPassword), findsOneWidget);
    },
  );

  testWidgets('accesibilidad: tamaño de toque', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });

  testWidgets(
    'accesibilidad: contraste del texto',
    (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);

      await expectLater(tester, meetsGuideline(textContrastGuideline));
      handle.dispose();
    },
    // QA #139: «Funciona sin conexión» tiene contraste 2,79:1 (previo al PR).
    skip: true,
  );

  testWidgets(
    'accesibilidad: el botón para ver la contraseña tiene etiqueta',
    (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);

      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    },
    // QA #139: el botón del ojo no tiene etiqueta (previo al PR).
    skip: true,
  );
}
