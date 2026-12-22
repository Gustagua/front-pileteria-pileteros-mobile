// QA #43 (SYNC-42): la pantalla «Actualizá la app», vista por una persona.
// Criterios de aceptación del issue, estados, accesibilidad (toque, etiquetas,
// contraste, foco, lector de pantalla), tamaños, tema claro y oscuro, Android
// e iPhone, y lo que pasa con lo que había abierto debajo (botón «atrás» del
// sistema, foco, diálogos, avisos). Sobre la guarda real (`AppUpdateGuard`)
// con el tema real de la app (`GustaguaTheme`).
//
// Capturas (fuera del repo): `--dart-define=QA_CAPTURAS=<carpeta>`.
// Los hallazgos abiertos están omitidos con «QA #43: …»; para verlos fallar:
// `--dart-define=QA_SIN_SKIP=true`. Al arreglarlos, se saca el bloque
// `if (_omitir(…)) return;` del test.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/services/app_version.dart';
import 'package:gpg/infra/app_version/app_version_gate.dart';
import 'package:gpg/infra/app_version/version_requirement.dart';
import 'package:gpg/presentation/features/app_update/app_update.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

final _tienda = Uri.parse(
  'https://play.google.com/store/apps/details?id=com.gustagua.gpg',
);

class _Rig {
  _Rig({String installed = '2.1.5'}) : _installed = installed;

  final String _installed;
  VersionRequirement? fila;
  Object? falla;
  late final AppVersionGate gate = AppVersionGate(
    installedVersion: () async => _installed,
    source: () async {
      final e = falla;
      if (e != null) throw e;
      return fila;
    },
  );
  final abiertos = <Uri>[];
}

/// La app de abajo: un campo, un botón que abre otra pantalla, un diálogo y un
/// aviso (SnackBar), como cualquier pantalla real.
class _Home extends StatelessWidget {
  const _Home();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const TextField(
            key: Key('campo'),
            autofocus: true,
            decoration: InputDecoration(labelText: 'Observaciones'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const _Formulario()),
            ),
            child: const Text('Nuevo reporte'),
          ),
          TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const AlertDialog(title: Text('Un diálogo')),
            ),
            child: const Text('Abrir diálogo'),
          ),
          TextButton(
            onPressed: () => ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Reporte enviado'))),
            child: const Text('Avisar'),
          ),
        ],
      ),
    ),
  );
}

class _Formulario extends StatelessWidget {
  const _Formulario();
  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: TextField(
        key: Key('formulario'),
        decoration: InputDecoration(labelText: 'Detalle del reporte'),
      ),
    ),
  );
}

/// Roboto del SDK: sin ella el test usa Ahem y el texto ocupa casi el doble.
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

Future<void> _pump(
  WidgetTester tester,
  _Rig rig, {
  Size size = const Size(360, 800),
  ThemeData? theme,
  double textScale = 1,
  double dpr = 1,
}) async {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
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
          child: AppUpdateGuard(
            gate: rig.gate,
            openStore: (url) async {
              rig.abiertos.add(url);
              return true;
            },
            child: child!,
          ),
        ),
        home: const _Home(),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _consultar(WidgetTester tester, _Rig rig) async {
  await tester.runAsync(rig.gate.check);
  await tester.pump();
}

Future<void> _bloquear(WidgetTester tester, _Rig rig) async {
  rig.fila = VersionRequirement(minVersion: '2.2.0', updateUrl: _tienda);
  await _consultar(tester, rig);
}

Future<void> _capturar(WidgetTester tester, String nombre) async {
  if (_capturas.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_raiz),
  );
  final image = await tester.runAsync(() => boundary.toImage());
  final bytes = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.png),
  );
  Directory(_capturas).createSync(recursive: true);
  File('$_capturas/$nombre.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

// Provisorio: con --dart-define=QA_SIN_SKIP=1 corren los tests omitidos.
bool _omitir(String motivo) {
  if (const bool.fromEnvironment('QA_SIN_SKIP')) return false;
  markTestSkipped(motivo);
  return true;
}

void main() {
  setUpAll(_cargarFuentes);

  group('criterios de aceptación', () {
    testWidgets('versión menor a la mínima: pantalla de actualizar y no deja '
        'seguir', (tester) async {
      final rig = _Rig();
      await _pump(tester, rig);
      await _bloquear(tester, rig);

      expect(find.text('Actualizá la app'), findsOneWidget);
      expect(find.text('Actualizar'), findsOneWidget);
      // No se puede seguir: nada de lo de abajo se ve ni responde.
      expect(find.text('Nuevo reporte'), findsNothing);
      expect(find.byKey(const Key('campo')), findsNothing);
      await _capturar(tester, 'bloqueada-360-claro');
    });

    for (final caso in {
      'igual': '2.1.5',
      'mayor': '2.1.4',
      'igual con compilación': '2.1.5+9',
    }.entries) {
      testWidgets('versión ${caso.key} a la mínima: no bloquea', (
        tester,
      ) async {
        final rig = _Rig();
        await _pump(tester, rig);
        rig.fila = VersionRequirement(minVersion: caso.value);
        await _consultar(tester, rig);

        expect(find.text('Actualizá la app'), findsNothing);
        expect(find.text('Nuevo reporte'), findsOneWidget);
      });
    }

    testWidgets('lectura fallida por falta de red: no bloquea', (tester) async {
      final rig = _Rig()..falla = const SocketException('sin red');
      await _pump(tester, rig);
      await _consultar(tester, rig);

      expect(find.text('Actualizá la app'), findsNothing);
      expect(find.text('Nuevo reporte'), findsOneWidget);
    });

    testWidgets('sin red después de estar bloqueada: sigue bloqueada', (
      tester,
    ) async {
      final rig = _Rig();
      await _pump(tester, rig);
      await _bloquear(tester, rig);
      rig.falla = const SocketException('sin red');
      await _consultar(tester, rig);

      expect(find.text('Actualizá la app'), findsOneWidget);
      expect(find.text('Nuevo reporte'), findsNothing);
    });

    testWidgets('sin fila para la plataforma: no bloquea', (tester) async {
      final rig = _Rig();
      await _pump(tester, rig);
      rig.fila = null;
      await _consultar(tester, rig);

      expect(find.text('Actualizá la app'), findsNothing);
    });
  });

  group('lo que había abierto debajo', () {
    testWidgets('el foco del campo de abajo se suelta (sin teclado tapando el '
        'botón)', (tester) async {
      final rig = _Rig();
      await _pump(tester, rig);
      await tester.pump();
      bool enUnCampo() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>() !=
          null;
      expect(
        enUnCampo(),
        isTrue,
        reason: 'antes de bloquear, el campo tiene el foco',
      );

      await _bloquear(tester, rig);

      expect(enUnCampo(), isFalse);
    });

    testWidgets('un diálogo abierto antes de bloquear no se ve encima', (
      tester,
    ) async {
      final rig = _Rig();
      await _pump(tester, rig);
      await tester.tap(find.text('Abrir diálogo'));
      await tester.pumpAndSettle();
      expect(find.text('Un diálogo'), findsOneWidget);

      await _bloquear(tester, rig);
      await tester.pumpAndSettle();

      expect(find.text('Un diálogo'), findsNothing);
      expect(find.text('Actualizá la app'), findsOneWidget);
    });

    testWidgets('el lector de pantalla no llega a lo de abajo', (tester) async {
      final handle = tester.ensureSemantics();
      final rig = _Rig();
      await _pump(tester, rig);
      await _bloquear(tester, rig);

      expect(find.bySemanticsLabel('Observaciones'), findsNothing);
      expect(find.bySemanticsLabel('Nuevo reporte'), findsNothing);
      expect(find.bySemanticsLabel('Actualizar'), findsOneWidget);
      handle.dispose();
    });

    testWidgets(
      'control: sin bloqueo, «atrás» del sistema vuelve a la pantalla '
      'anterior',
      (tester) async {
        final rig = _Rig();
        await _pump(tester, rig);
        await tester.tap(find.text('Nuevo reporte'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('formulario')), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('formulario')), findsNothing);
        expect(find.text('Nuevo reporte'), findsOneWidget);
      },
    );

    testWidgets('botón «atrás» del sistema: no cierra lo de abajo mientras '
        'está bloqueada', (tester) async {
      final rig = _Rig();
      await _pump(tester, rig);
      await tester.tap(find.text('Nuevo reporte'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('formulario')), 'a medias');
      await _bloquear(tester, rig);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // La mínima baja: la persona vuelve a lo que estaba haciendo.
      rig.fila = const VersionRequirement(minVersion: '2.0.0');
      await _consultar(tester, rig);
      expect(find.byKey(const Key('formulario')), findsOneWidget);
      expect(find.text('a medias'), findsOneWidget);
    });

    testWidgets('un aviso (SnackBar) de la app de abajo no se ve sobre '
        '«Actualizá la app»', (tester) async {
      if (_omitir(
        'QA #43: un aviso (SnackBar) de la app oculta aparece sobre '
        '«Actualizá la app»',
      )) {
        return;
      }
      final rig = _Rig();
      await _pump(tester, rig);
      await tester.tap(find.text('Avisar'));
      await tester.pump();
      await _bloquear(tester, rig);
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Reporte enviado'), findsNothing);
    });
  });

  group('accesibilidad', () {
    final temas = {'claro': GustaguaTheme.light, 'oscuro': GustaguaTheme.dark};
    for (final tema in temas.entries) {
      for (final plataforma in [TargetPlatform.android, TargetPlatform.iOS]) {
        testWidgets('${tema.key} en ${plataforma.name}: toque, etiquetas y '
            'contraste', (tester) async {
          debugDefaultTargetPlatformOverride = plataforma;
          final handle = tester.ensureSemantics();
          try {
            final rig = _Rig();
            await _pump(tester, rig, theme: tema.value, dpr: 3);
            await _bloquear(tester, rig);

            await _capturar(
              tester,
              'bloqueada-360-${tema.key}-${plataforma.name}',
            );
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            // La guía mide sobre la captura: con letra de 12 px en tema claro
            // da falsos positivos (ver «contraste del texto chico»).
            if (tema.key == 'oscuro') {
              await expectLater(tester, meetsGuideline(textContrastGuideline));
            }
          } finally {
            debugDefaultTargetPlatformOverride = null;
            handle.dispose();
          }
        });
      }
    }

    testWidgets('control: Tab sin bloqueo mueve el foco', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextButton(onPressed: () {}, child: const Text('Hola')),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    });

    testWidgets('Tab llega a «Actualizar» y Enter lo activa', (tester) async {
      if (_omitir(
        'QA #43: con teclado, Tab no llega a «Actualizar» (el foco queda '
        'sin dueño porque la pantalla está fuera del Navigator y lo de abajo '
        'está excluido)',
      )) {
        return;
      }
      final rig = _Rig();
      await _pump(tester, rig);
      await _bloquear(tester, rig);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final foco = FocusManager.instance.primaryFocus;
      expect(foco, isNotNull);
      expect(
        foco!.context!.findAncestorWidgetOfExactType<UpdateRequiredScreen>(),
        isNotNull,
        reason: 'el foco con Tab debe caer dentro de «Actualizá la app»',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(rig.abiertos, [_tienda]);
    });

    test(
      'contraste del texto chico (versiones y avisos) en claro y oscuro',
      () {
        double ratio(Color a, Color b) {
          final l1 = a.computeLuminance(), l2 = b.computeLuminance();
          final hi = l1 > l2 ? l1 : l2, lo = l1 > l2 ? l2 : l1;
          return (hi + 0.05) / (lo + 0.05);
        }

        for (final tema in {
          'claro': GustaguaTheme.light,
          'oscuro': GustaguaTheme.dark,
        }.entries) {
          final c = tema.value.colorScheme;
          final fondo = c.surface;
          final versiones = Color.alphaBlend(
            c.onSurface.withValues(alpha: 0.7),
            fondo,
          );
          expect(
            ratio(versiones, fondo),
            greaterThanOrEqualTo(4.5),
            reason: 'versiones, tema ${tema.key}',
          );
          expect(
            ratio(c.error, fondo),
            greaterThanOrEqualTo(4.5),
            reason: 'aviso de error, tema ${tema.key}',
          );
          expect(
            ratio(c.onSurface, fondo),
            greaterThanOrEqualTo(4.5),
            reason: 'texto principal, tema ${tema.key}',
          );
        }
      },
    );

    testWidgets('el título es un encabezado para el lector de pantalla', (
      tester,
    ) async {
      if (_omitir(
        'QA #43: «Actualizá la app» no está marcado como encabezado '
        '(Semantics header) para el lector de pantalla',
      )) {
        return;
      }
      final handle = tester.ensureSemantics();
      final rig = _Rig();
      await _pump(tester, rig);
      await _bloquear(tester, rig);

      final nodo = tester.getSemantics(find.text('Actualizá la app'));
      expect(nodo.flagsCollection.isHeader, isTrue);
      handle.dispose();
    });
  });

  group('tamaños y texto', () {
    final tamanos = {
      'chico-320x568': const Size(320, 568),
      'telefono-360x800': const Size(360, 800),
      'apaisado-800x360': const Size(800, 360),
      'tableta-800x1280': const Size(800, 1280),
    };
    for (final t in tamanos.entries) {
      for (final escala in [1.0, 2.0]) {
        testWidgets('${t.key} con texto al ${(escala * 100).round()} %: sin '
            'desborde y el botón se alcanza', (tester) async {
          final rig = _Rig();
          await _pump(tester, rig, size: t.value, textScale: escala);
          await _bloquear(tester, rig);

          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.text('Actualizar'));
          await tester.pump();
          final caja = tester.getRect(find.text('Actualizar'));
          expect(caja.left, greaterThanOrEqualTo(0));
          expect(caja.right, lessThanOrEqualTo(t.value.width));
          expect(caja.bottom, lessThanOrEqualTo(t.value.height));
          await _capturar(
            tester,
            'bloqueada-${t.key}-texto${(escala * 100).round()}',
          );
        });
      }
    }

    testWidgets('la versión instalada y la mínima se ven tal cual', (
      tester,
    ) async {
      final rig = _Rig(installed: '2.1.5+3');
      await _pump(tester, rig);
      await _bloquear(tester, rig);
      expect(find.text('Tu versión: 2.1.5+3 · Mínima: 2.2.0'), findsOneWidget);
    });
  });

  group('casos límite', () {
    testWidgets('bloquea, desbloquea y vuelve a bloquear sin dejar restos', (
      tester,
    ) async {
      final rig = _Rig();
      await _pump(tester, rig);
      for (var i = 0; i < 3; i++) {
        await _bloquear(tester, rig);
        expect(find.text('Actualizá la app'), findsOneWidget);
        rig.fila = const VersionRequirement(minVersion: '2.0.0');
        await _consultar(tester, rig);
        expect(find.text('Actualizá la app'), findsNothing);
        expect(find.text('Nuevo reporte'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('el enlace de tienda cambia con la pantalla ya puesta', (
      tester,
    ) async {
      final rig = _Rig();
      await _pump(tester, rig);
      await _bloquear(tester, rig);
      final otra = Uri.parse('https://apps.apple.com/app/id1');
      rig.fila = VersionRequirement(minVersion: '2.2.0', updateUrl: otra);
      await _consultar(tester, rig);

      await tester.tap(find.text('Actualizar'));
      await tester.pump();
      expect(rig.abiertos, [otra]);
    });

    testWidgets('mínima con espacios o texto raro: no explota ni bloquea mal', (
      tester,
    ) async {
      final rig = _Rig();
      await _pump(tester, rig);
      for (final raro in ['v2.2.0', '2.2', '😀', '', '   ', '2.2.0.1']) {
        rig.fila = VersionRequirement.fromRow({'min_version': raro});
        await _consultar(tester, rig);
        expect(tester.takeException(), isNull, reason: 'min_version "$raro"');
      }
    });
  });

  group('comparación de versiones vista desde la pantalla', () {
    // (instalada, mínima, bloquea)
    final casos = [
      ('2.9.0', '2.10.0', true),
      ('2.10.0', '2.9.0', false),
      ('2.1.5', '2.1.5', false),
      ('2.1.5+9', '2.1.5+1', false),
      ('2.2.0-beta.1', '2.2.0', true),
      ('2.2', '2.2.0', false),
      ('1.99.99', '2.0.0', true),
      ('3.0.0', '2.99.99', false),
    ];
    for (final (instalada, minima, bloquea) in casos) {
      testWidgets('instalada $instalada, mínima $minima: '
          '${bloquea ? 'bloquea' : 'no bloquea'}', (tester) async {
        final rig = _Rig(installed: instalada);
        await _pump(tester, rig);
        rig.fila = VersionRequirement(minVersion: minima, updateUrl: _tienda);
        await _consultar(tester, rig);

        expect(
          find.text('Actualizá la app'),
          bloquea ? findsOneWidget : findsNothing,
        );
      });
    }

    test('«2.2» y «2.2.0» son la misma versión', () {
      expect(AppVersion.tryParse('2.2'), AppVersion.tryParse('2.2.0'));
    });
  });
}
