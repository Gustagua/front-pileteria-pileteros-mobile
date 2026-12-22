// QA de mobile#131 (usar el LoggerPort de lib-core). Lo que una persona ve del
// logger es «Logs del Worker»: se arma con el `service_locator` real (su
// cadena CrashReporting → Persistent → Console) y se mira esa pantalla.
//
// Con `--dart-define=QA_CAPTURAS=<carpeta>` guarda una captura PNG de cada
// estado (revisión visual).

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/core/service_locator.dart';
import 'package:gpg/infra/crash_reporting/crash_reporter.dart';
import 'package:gpg/presentation/features/settings/views/worker_logs_view.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;
import 'package:gustagua_ui/gustagua_ui.dart';

const _capturas = String.fromEnvironment('QA_CAPTURAS');
final _raiz = GlobalKey();

class _Reporter implements CrashReporter {
  final List<String> errores = [];

  @override
  bool get isEnabled => true;

  @override
  void captureError(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => errores.add('$message|$exception');

  @override
  void captureMeasurement(String name, {Map<String, dynamic>? ctx}) {}

  @override
  void identifyUser(String userId) {}

  @override
  void clearUser() {}
}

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

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final reporter = _Reporter();
  late Directory dir;

  setUpAll(() async {
    await _cargarFuentes();
    dir = await Directory.systemTemp.createTemp('qa131');
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['wifi'],
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (_) async => null,
    );

    sl.crashReporter = reporter;
    await sl.init();
    sl.logger.debug('Depurando el catálogo');
    sl.logger.warn(
      'Reintento de envío',
      ctx: {'access_token': 'abc123', 'intento': 2},
    );
    sl.logger.error(
      'No se pudo enviar el reporte',
      exception: const SocketException('sin red'),
      stackTrace: StackTrace.current,
      ctx: {'event': 'qa_131'},
    );
  });

  tearDownAll(() async {
    await sl.workerLogsBox.close();
    await dir.delete(recursive: true);
  });

  test('el logger de la app es el LoggerPort de gustagua_core', () {
    expect(sl.logger, isA<LoggerPort>());
  });

  test('cada nivel queda persistido, sin el token y con la excepción', () {
    final entradas = sl.workerLogsBox.values.toList();
    expect(
      entradas.map((e) => e.level).toSet(),
      containsAll(['DEBUG', 'INFO', 'WARN', 'ERROR']),
    );
    expect(entradas.map((e) => e.source).toSet(), {'main'});
    expect(entradas.map((e) => e.tag).toSet(), {'GPG/main'});

    final warn = entradas.firstWhere((e) => e.level == 'WARN');
    expect(warn.contextJson, contains('<redacted>'));
    expect(warn.contextJson, isNot(contains('abc123')));

    final error = entradas.firstWhere((e) => e.level == 'ERROR');
    expect(error.contextJson, contains('sin red'));
    expect(error.contextJson, contains('stack_trace'));
    expect(reporter.errores, [
      'No se pudo enviar el reporte|SocketException: sin red',
    ]);
  });

  Future<void> montar(
    WidgetTester tester, {
    required ThemeData theme,
    Size size = const Size(360, 800),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _raiz,
        child: MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const WorkerLogsView(),
        ),
      ),
    );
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

  for (final (nombre, tema) in [
    ('claro', GustaguaTheme.light),
    ('oscuro', GustaguaTheme.dark),
  ]) {
    testWidgets('«Logs del Worker» muestra y filtra lo logueado ($nombre)', (
      tester,
    ) async {
      await montar(tester, theme: tema);
      expect(find.text('No se pudo enviar el reporte'), findsOneWidget);
      expect(find.text('Reintento de envío'), findsOneWidget);
      await capturar(tester, 'logs-$nombre');

      final error = find.widgetWithText(FilterChip, 'ERROR');
      await tester.ensureVisible(error);
      await tester.pumpAndSettle();
      await tester.tap(error);
      await tester.pumpAndSettle();
      expect(find.text('No se pudo enviar el reporte'), findsOneWidget);
      expect(find.text('Reintento de envío'), findsNothing);

      await tester.tap(find.text('No se pudo enviar el reporte'));
      await tester.pumpAndSettle();
      expect(find.textContaining('qa_131'), findsOneWidget);
      await capturar(tester, 'logs-$nombre-error-abierto');

      final worker = find.widgetWithText(FilterChip, 'worker');
      await tester.ensureVisible(worker);
      await tester.pumpAndSettle();
      await tester.tap(worker);
      await tester.pumpAndSettle();
      expect(find.text('No hay logs registrados'), findsOneWidget);
      await capturar(tester, 'logs-$nombre-vacio');
    });

    // El bump de gustagua_ui (v0.1.0 → v0.2.0) cambia el color de los
    // TextButton del tema claro: se mide en un diálogo que usa el del tema.
    testWidgets('«¿Limpiar logs?» se lee y se cancela sin borrar ($nombre)', (
      tester,
    ) async {
      final antes = sl.workerLogsBox.length;
      await montar(tester, theme: tema);
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Limpiar logs'));
      await tester.pumpAndSettle();
      await capturar(tester, 'limpiar-$nombre');

      final handle = tester.ensureSemantics();
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      handle.dispose();

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(sl.workerLogsBox.length, antes);
    });
  }

  testWidgets('sin desbordes en 320x568 con texto al 200 %', (tester) async {
    await montar(
      tester,
      theme: GustaguaTheme.light,
      size: const Size(320, 568),
      textScale: 2,
    );
    await capturar(tester, 'logs-320-x2');
    expect(tester.takeException(), isNull);
  });
}
