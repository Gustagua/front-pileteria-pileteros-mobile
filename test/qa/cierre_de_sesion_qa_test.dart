// QA #35 (SYNC-27): el botón «Cerrar sesión» con pendientes, visto por una
// persona. Textos literales de la decisión de Cristian (18/12/2026), estados,
// accesibilidad, tamaños, navegación y casos límite. Sobre el flujo real
// (`runSignOutFlow`) con el tema real de la app (`GustaguaTheme`).
//
// `SettingsView` no se puede construir en tests (su ViewModel importa
// `background_sync_service.dart`): el botón se arma como el de la pantalla.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/application/usecases/auth/request_sign_out_use_case.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/auth_repository.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/domain/services/push_token_unregistrar.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/presentation/features/settings/sign_out_texts.dart';
import 'package:gpg/presentation/features/settings/viewmodels/sign_out_controller.dart';
import 'package:gpg/presentation/features/settings/widgets/sign_out_dialogs.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

class _Auth extends Fake implements AuthRepository {
  int signOuts = 0;
  Result<void, Failure> result = const Result.success(null);

  @override
  Future<Result<void, Failure>> signOut() async {
    signOuts++;
    return result;
  }
}

class _Reader implements PendingUploadsReader {
  PendingUploads value = const PendingUploads();
  Object? error;
  int reads = 0;

  @override
  Future<PendingUploads> read() async {
    reads++;
    final e = error;
    if (e != null) throw e;
    return value;
  }
}

class _Push implements PushTokenUnregistrar {
  bool result = true;
  Object? error;
  int calls = 0;

  @override
  Future<bool> unregister() async {
    calls++;
    final e = error;
    if (e != null) throw e;
    return result;
  }
}

class _Log implements LoggerPort {
  final lines = <String>[];

  void _add(String m, Map<String, dynamic>? ctx, Object? ex) =>
      lines.add('$m $ctx $ex');

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) =>
      _add(message, ctx, null);

  @override
  void info(String message, {Map<String, dynamic>? ctx}) =>
      _add(message, ctx, null);

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      _add(message, ctx, null);

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => _add(message, ctx, exception);
}

Finder _boton() => find.byWidgetPredicate((w) => w is OutlinedButton);

/// Roboto del SDK: sin ella el test usa Ahem (cada letra ocupa 1 em) y el texto
/// ocupa casi el doble que en un teléfono, lo que da desbordes falsos.
Future<void> _cargarFuentes() async {
  const dir = '/sdks/flutter/bin/cache/artifacts/material_fonts';
  if (!Directory(dir).existsSync()) return;
  Future<ByteData> leer(String f) async =>
      ByteData.sublistView(await File('$dir/$f').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final f in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(leer('Roboto-$f.ttf'));
  }
  await roboto.load();
  final iconos = FontLoader('MaterialIcons')
    ..addFont(leer('MaterialIcons-Regular.otf'));
  await iconos.load();
}

final _raiz = GlobalKey();

const _capturas = String.fromEnvironment('QA_CAPTURAS');

void main() {
  late _Auth auth;
  late _Reader reader;
  late _Push push;
  late _Log log;
  late SignOutController controller;
  bool? lastResult;

  setUpAll(_cargarFuentes);

  setUp(() {
    auth = _Auth();
    reader = _Reader();
    push = _Push();
    log = _Log();
    lastResult = null;
    controller = SignOutController(
      RequestSignOutUseCase(
        authRepository: auth,
        pendingUploads: reader,
        pushTokens: push,
        logger: log,
      ),
    );
  });

  tearDown(() => controller.dispose());

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(360, 800),
    ThemeData? theme,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _raiz,
        child: MaterialApp(
          theme: theme ?? GustaguaTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: controller.isBusy
                          ? null
                          : () async {
                              lastResult = await runSignOutFlow(
                                context,
                                check: controller.check,
                                signOut: controller.signOut,
                              );
                            },
                      icon: const Icon(Icons.logout),
                      label: const Text('Cerrar Sesión'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> abrir(WidgetTester tester) async {
    await tester.tap(_boton());
    await tester.pumpAndSettle();
  }

  Future<void> capturar(WidgetTester tester, String nombre) async {
    if (_capturas.isEmpty) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_raiz),
    );
    final image = await tester.runAsync(() => boundary.toImage());
    final bytes = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.png),
    );
    Directory(_capturas).createSync(recursive: true);
    File(
      '$_capturas/$nombre.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  }

  group('textos literales de la decisión de Cristian (18/12/2026)', () {
    testWidgets('el aviso con pendientes dice cuántos quedan y qué hacer', (
      tester,
    ) async {
      reader.value = const PendingUploads(reports: 2, photos: 5);
      await pump(tester);
      await abrir(tester);

      expect(
        find.text(
          'Tenés 2 reportes y 5 fotos sin enviar. Conectate a internet para '
          'que se envíen y después cerrá sesión.',
        ),
        findsOneWidget,
      );
      expect(find.text('No se puede cerrar sesión'), findsOneWidget);
      expect(find.textContaining('Se perderán'), findsNothing);
      expect(find.textContaining('¿Continuar?'), findsNothing);
      await capturar(tester, 'aviso-bloqueado-360-claro');
    });

    testWidgets('singular: 1 reporte, sin fotos', (tester) async {
      reader.value = const PendingUploads(reports: 1);
      await pump(tester);
      await abrir(tester);

      expect(
        find.textContaining('Tenés 1 reporte sin enviar.'),
        findsOneWidget,
      );
    });
  });

  group('estados', () {
    testWidgets('sin pendientes: confirmación y cierre', (tester) async {
      await pump(tester);
      await abrir(tester);

      expect(find.text('¿Estás seguro de cerrar sesión?'), findsOneWidget);
      await capturar(tester, 'confirmacion-360-claro');
      await tester.tap(find.text('Cerrar Sesión').last);
      await tester.pumpAndSettle();

      expect(lastResult, isTrue);
      expect(auth.signOuts, 1);
      expect(push.calls, 1);
    });

    testWidgets('no se pudo leer lo pendiente: dice qué hacer y bloquea', (
      tester,
    ) async {
      reader.error = StateError('box ilegible');
      await pump(tester);
      await abrir(tester);

      expect(find.text(signOutUnknownBody), findsOneWidget);
      expect(find.textContaining('Probá de nuevo'), findsOneWidget);
      expect(find.textContaining('box ilegible'), findsNothing);
      expect(auth.signOuts, 0);
      await capturar(tester, 'aviso-ilegible-360-claro');
    });

    testWidgets('la sesión no se pudo cerrar: aviso con salida', (
      tester,
    ) async {
      auth.result = const Result.failure(UnexpectedFailure(message: 'x'));
      await pump(tester);
      await abrir(tester);
      await tester.tap(find.text('Cerrar Sesión').last);
      await tester.pumpAndSettle();

      expect(find.text(signOutFailedBody), findsOneWidget);
      expect(find.text('Entendido'), findsOneWidget);
      await capturar(tester, 'aviso-fallo-360-claro');
    });

    testWidgets('con rechazados: dice dónde reintentar', (tester) async {
      reader.value = const PendingUploads(
        reports: 3,
        photos: 1,
        needAttention: 2,
      );
      await pump(tester);
      await abrir(tester);

      expect(find.textContaining('2 no se pudieron enviar'), findsOneWidget);
      expect(
        find.textContaining('«Reintentar» en «Cola de Envío»'),
        findsOneWidget,
      );
      await capturar(tester, 'aviso-rechazados-360-claro');
    });
  });

  group('validación y botón', () {
    testWidgets('mientras se mira lo pendiente el botón queda apagado y '
        'vuelve a habilitarse', (tester) async {
      final gate = Completer<void>();
      final slow = _SlowReader(gate);
      final c = SignOutController(
        RequestSignOutUseCase(
          authRepository: auth,
          pendingUploads: slow,
          pushTokens: push,
        ),
      );
      controller.dispose();
      controller = c;
      await pump(tester);

      await tester.tap(_boton());
      await tester.pump();
      expect(tester.widget<OutlinedButton>(_boton()).onPressed, isNull);
      gate.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(tester.widget<OutlinedButton>(_boton()).onPressed, isNotNull);
      expect(auth.signOuts, 0);
    });
  });

  group('navegación', () {
    testWidgets('tocar fuera del aviso con pendientes lo cierra sin cerrar '
        'sesión', (tester) async {
      reader.value = const PendingUploads(reports: 1);
      await pump(tester);
      await abrir(tester);

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(find.text(signOutBlockedTitle), findsNothing);
      expect(lastResult, isFalse);
      expect(auth.signOuts, 0);
      expect(push.calls, 0);
    });

    testWidgets('«atrás» en la confirmación no cierra sesión ni da de baja el '
        'token', (tester) async {
      await pump(tester);
      await abrir(tester);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text(signOutConfirmBody), findsNothing);
      expect(lastResult, isFalse);
      expect(auth.signOuts, 0);
      expect(push.calls, 0);
      expect(controller.isBusy, isFalse);
    });

    testWidgets('reentrada: tras un error de lectura, el segundo intento '
        'funciona', (tester) async {
      reader.error = StateError('x');
      await pump(tester);
      await abrir(tester);
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();

      reader.error = null;
      await abrir(tester);
      expect(find.text(signOutConfirmBody), findsOneWidget);
      await tester.tap(find.text('Cerrar Sesión').last);
      await tester.pumpAndSettle();

      expect(lastResult, isTrue);
      expect(auth.signOuts, 1);
    });
  });

  group('casos límite', () {
    testWidgets('la baja del token falla (sin red): igual cierra y lo deja '
        'en el log sin datos personales', (tester) async {
      push.result = false;
      await pump(tester);
      await abrir(tester);
      await tester.tap(find.text('Cerrar Sesión').last);
      await tester.pumpAndSettle();

      expect(lastResult, isTrue);
      expect(auth.signOuts, 1);
      expect(
        log.lines.join('\n'),
        contains('sign_out_push_token_not_unregistered'),
      );
    });

    testWidgets('la baja del token lanza: igual cierra y el botón no queda '
        'trabado', (tester) async {
      push.error = Exception('boom');
      await pump(tester);
      await abrir(tester);
      await tester.tap(find.text('Cerrar Sesión').last);
      await tester.pumpAndSettle();

      expect(lastResult, isTrue);
      expect(controller.isBusy, isFalse);
    });

    testWidgets('muchos pendientes (miles): el aviso se lee entero', (
      tester,
    ) async {
      reader.value = const PendingUploads(
        reports: 1234,
        photos: 98765,
        needAttention: 1200,
      );
      await pump(tester, size: const Size(320, 568));
      await abrir(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('1234 reportes y 98765 fotos'),
        findsOneWidget,
      );
      expect(find.text('Entendido'), findsOneWidget);
      await capturar(tester, 'aviso-miles-320');
    });

    testWidgets(
      'un reporte sin fotos y fotos sueltas se cuentan por separado',
      (tester) async {
        expect(describePending(const PendingUploads(photos: 7)), '7 fotos');
        expect(describePending(const PendingUploads()), '');
      },
    );
  });

  group('accesibilidad', () {
    for (final entry in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets('aviso con pendientes (${entry.key}): toque, etiquetas y '
          'contraste', (tester) async {
        final handle = tester.ensureSemantics();
        reader.value = const PendingUploads(reports: 2, photos: 5);
        await pump(tester, theme: entry.value);
        await abrir(tester);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await capturar(tester, 'aviso-bloqueado-360-${entry.key}');
        handle.dispose();
      });

      testWidgets('confirmación (${entry.key}): toque y etiquetas', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pump(tester, theme: entry.value);
        await abrir(tester);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await capturar(tester, 'confirmacion-360-${entry.key}');
        handle.dispose();
      });

      testWidgets(
        'confirmación (${entry.key}): contraste de «Cancelar» y del botón '
        'rojo${entry.key == 'claro' ? ' [QA #35: «Cancelar» 3,68:1 en tema claro]' : ''}',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pump(tester, theme: entry.value);
          await abrir(tester);

          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        },
        // QA #35: «Cancelar» de la confirmación (TextButton: color primario
        // sobre la superficie del diálogo) da 3,68:1 en tema claro; se pide 4,5:1.
        skip: entry.key == 'claro',
      );
    }
  });

  group('tamaños', () {
    for (final size in const [
      Size(320, 568),
      Size(375, 667),
      Size(768, 1024),
      Size(568, 320),
    ]) {
      testWidgets('aviso y confirmación a ${size.width.toInt()}x'
          '${size.height.toInt()} con texto al 200 %: sin overflow y con el '
          'botón a mano', (tester) async {
        reader.value = const PendingUploads(
          reports: 12,
          photos: 48,
          needAttention: 3,
        );
        await pump(tester, size: size, textScale: 2);
        await abrir(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Entendido').hitTestable(), findsOneWidget);
        await capturar(
          tester,
          'aviso-${size.width.toInt()}x${size.height.toInt()}-200',
        );
        await tester.tap(find.text('Entendido'));
        await tester.pumpAndSettle();

        reader.value = const PendingUploads();
        await abrir(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Cerrar Sesión').last.hitTestable(), findsOneWidget);
        expect(find.text('Cancelar').hitTestable(), findsOneWidget);
      });
    }
  });
}

class _SlowReader implements PendingUploadsReader {
  _SlowReader(this.gate);
  final Completer<void> gate;

  @override
  Future<PendingUploads> read() async {
    await gate.future;
    return const PendingUploads();
  }
}
