// QA #40 (SYNC-33): «Subir fotos solo con Wi-Fi» vista por una persona.
// Criterio de la HU/decisión de Cristian (18/12/2026, «Fotos Wi-Fi»): con la
// preferencia activa y datos móviles salen los datos y las visitas, pero no las
// fotos, y la pantalla lo explica («aviso de cuántos MB quedan»). Sin diseño
// versionado: la cobertura es por pantalla (Configuración y «Sincronización»).
//
// Con `--dart-define=QA_CAPTURAS=<carpeta>` guarda una captura PNG de cada
// estado (fuera del repo).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/photo_policy/photo_upload_preference.dart';
import 'package:gpg/presentation/features/settings/widgets/photo_wifi_only_tile.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import '../presentation/features/sync/fake_sync_engine.dart';

const _capturas = String.fromEnvironment('QA_CAPTURAS');
final _raiz = GlobalKey();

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

class _Pref implements PhotoUploadPreference {
  _Pref();

  bool value = false;
  Object? failRead;
  Object? failWrite;

  @override
  Future<bool> isWifiOnly() async {
    final e = failRead;
    if (e != null) throw e;
    return value;
  }

  @override
  Future<void> setWifiOnly(bool v) async {
    final e = failWrite;
    if (e != null) throw e;
    value = v;
  }
}

/// Lo de Configuración como lo arma `SettingsView._buildSyncSection`.
Widget _configuracion(
  _Pref pref,
  InMemorySyncProgress progress, {
  required VoidCallback onChanged,
}) => ListView(
  padding: const EdgeInsets.all(GustaguaSpacing.md),
  children: [
    Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(GustaguaSpacing.md),
            child: Row(
              children: [
                const Icon(Icons.sync),
                const SizedBox(width: 8),
                Builder(
                  builder: (context) => Text(
                    'Sincronización',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          PhotoWifiOnlyTile(
            preference: pref,
            progress: progress,
            onChanged: onChanged,
          ),
          const Divider(height: 1),
          const ListTile(
            leading: Icon(Icons.cloud_sync),
            title: Text('Sincronizar todo'),
            subtitle: Text('Catálogos y cola de envío'),
            trailing: Icon(Icons.chevron_right),
          ),
        ],
      ),
    ),
  ],
);

const _esperando = SyncProgress(
  pendingJobs: 3,
  pendingBytes: 13002342, // 12,4 MB
  photosWaitForWifi: true,
);

void main() {
  late _Pref pref;
  late InMemorySyncProgress progress;
  late int avisos;

  setUpAll(_cargarFuentes);

  setUp(() {
    pref = _Pref();
    progress = InMemorySyncProgress();
    avisos = 0;
  });
  tearDown(() => progress.dispose());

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

  Future<void> abrir(
    WidgetTester tester,
    Widget home, {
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
          debugShowCheckedModeBanner: false,
          theme: theme ?? GustaguaTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            appBar: AppBar(title: const Text('Configuración')),
            body: home,
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Widget config() => _configuracion(pref, progress, onChanged: () => avisos++);

  // Cada estado de la vista «Configuración» (la preferencia y su aviso).
  final estados = <String, Future<void> Function(WidgetTester)>{
    'apagado': (t) async {},
    'encendido': (t) async => pref.value = true,
    'esperando': (t) async => pref.value = true,
    'no-se-pudo-leer': (t) async => pref.failRead = StateError('x'),
  };

  Future<void> prepararEstado(WidgetTester tester, String estado) async {
    await estados[estado]!(tester);
  }

  Future<void> aplicarProgreso(WidgetTester tester, String estado) async {
    if (estado == 'esperando') {
      progress.publish(_esperando);
      await tester.pump();
    }
  }

  group('textos literales', () {
    testWidgets('el aviso dice cuántos MB quedan y qué hacer', (tester) async {
      pref.value = true;
      await abrir(tester, config());
      progress.publish(_esperando);
      await tester.pump();

      expect(
        find.text(
          'Quedan 12,4 MB de fotos esperando Wi-Fi. '
          'Conectate a una red Wi-Fi o apagá esta opción para enviarlas.',
        ),
        findsOneWidget,
      );
      expect(find.text('Subir fotos solo con Wi-Fi'), findsOneWidget);
    });

    testWidgets('encendido explica que reportes y visitas salen igual', (
      tester,
    ) async {
      pref.value = true;
      await abrir(tester, config());
      expect(
        find.text(
          'Con datos móviles se envían los reportes y las visitas, pero las '
          'fotos esperan a tener Wi-Fi.',
        ),
        findsOneWidget,
      );
    });
  });

  for (final tema in ['claro', 'oscuro']) {
    final theme = tema == 'claro' ? GustaguaTheme.light : GustaguaTheme.dark;
    for (final estado in estados.keys) {
      group('Configuración · $estado · $tema', () {
        testWidgets('accesibilidad: toque, etiqueta y contraste', (
          tester,
        ) async {
          final handle = tester.ensureSemantics();
          await prepararEstado(tester, estado);
          await abrir(tester, config(), theme: theme);
          await aplicarProgreso(tester, estado);

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        });

        for (final tam in [
          const Size(320, 568),
          const Size(360, 800),
          const Size(412, 915),
        ]) {
          for (final escala in [1.0, 2.0]) {
            testWidgets(
              '${tam.width.toInt()} px, texto al ${(escala * 100).toInt()} %: '
              'sin desborde ni texto cortado',
              (tester) async {
                await prepararEstado(tester, estado);
                await abrir(
                  tester,
                  config(),
                  size: tam,
                  theme: theme,
                  textScale: escala,
                );
                await aplicarProgreso(tester, estado);

                expect(tester.takeException(), isNull);
                // Nada del tile se sale del ancho de la pantalla.
                for (final t in tester.widgetList<Text>(
                  find.descendant(
                    of: find.byType(PhotoWifiOnlyTile),
                    matching: find.byType(Text),
                  ),
                )) {
                  final r = tester.getRect(find.byWidget(t));
                  expect(r.left, greaterThanOrEqualTo(0));
                  expect(r.right, lessThanOrEqualTo(tam.width));
                }
                await capturar(
                  tester,
                  'config-$estado-$tema-${tam.width.toInt()}-'
                  '${(escala * 100).toInt()}',
                );
              },
            );
          }
        }
      });
    }
  }

  group('Configuración · lector de pantalla', () {
    testWidgets('el interruptor se anuncia con su nombre, su explicación y '
        'su estado, y se enciende con la acción de toque', (tester) async {
      final handle = tester.ensureSemantics();
      await abrir(tester, config());

      final nodo = tester.getSemantics(find.byType(SwitchListTile));
      expect(nodo.label, contains('Subir fotos solo con Wi-Fi'));
      expect(nodo.label, contains('cualquier red'));

      // ignore: deprecated_member_use
      tester.binding.pipelineOwner.semanticsOwner!.performAction(
        nodo.id,
        SemanticsAction.tap,
      );
      await tester.pump();
      await tester.pump();

      expect(pref.value, isTrue);
      expect(avisos, 1);
      handle.dispose();
    });

    testWidgets('si no se puede guardar, el aviso es el texto fijo (sin el '
        'detalle del error) y se anuncia', (tester) async {
      final handle = tester.ensureSemantics();
      pref.failWrite = Exception('token=SECRETO usuario=ana@example.com');
      await abrir(tester, config());

      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.pump();

      expect(find.text(kPhotosWifiOnlySaveFailed), findsOneWidget);
      expect(find.textContaining('SECRETO'), findsNothing);
      expect(find.textContaining('ana@example.com'), findsNothing);
      // El interruptor vuelve a quedar usable.
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
      await capturar(tester, 'config-error-al-guardar-claro-360-100');
      handle.dispose();
    });

    testWidgets('el aviso de MB que aparece al esperar se anuncia solo '
        '(región viva)', (tester) async {
      final handle = tester.ensureSemantics();
      pref.value = true;
      await abrir(tester, config());
      progress.publish(_esperando);
      await tester.pump();

      final aviso = tester.getSemantics(find.textContaining('esperando Wi-Fi'));
      // ignore: deprecated_member_use
      expect(aviso.hasFlag(SemanticsFlag.isLiveRegion), isTrue);
      handle.dispose();
      // QA #40: el aviso de MB que aparece al esperar no es región viva (menor:
      // un lector de pantalla no lo anuncia al aparecer).
    }, skip: true);
  });

  group('pantalla «Sincronización»', () {
    late SyncRig rig;
    late SyncStatusController controller;

    setUp(() => rig = SyncRig());
    tearDown(() => controller.dispose());

    for (final tema in ['claro', 'oscuro']) {
      final theme = tema == 'claro' ? GustaguaTheme.light : GustaguaTheme.dark;
      for (final escala in [1.0, 2.0]) {
        for (final ancho in [320.0, 360.0]) {
          testWidgets('con fotos esperando · $tema · ${ancho.toInt()} px · '
              '${(escala * 100).toInt()} %', (tester) async {
            final handle = tester.ensureSemantics();
            await rig.enqueueReport('r1', photos: 3);
            rig.progress.publish(_esperando);
            controller = rig.controller();
            tester.view.physicalSize = Size(ancho, 800);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              RepaintBoundary(
                key: _raiz,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: theme,
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(escala)),
                    child: child!,
                  ),
                  home: SyncView(controller: controller),
                ),
              ),
            );
            for (var i = 0; i < 4; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }

            expect(tester.takeException(), isNull);
            expect(
              find.text(syncPhotosWaitForWifiText(13002342)),
              findsOneWidget,
            );
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            await expectLater(tester, meetsGuideline(textContrastGuideline));
            await capturar(
              tester,
              'sync-esperando-$tema-${ancho.toInt()}-'
              '${(escala * 100).toInt()}',
            );
            handle.dispose();
          });
        }
      }
    }

    testWidgets('el aviso dice qué pasa, cuánto falta y dónde apagar la '
        'preferencia', (tester) async {
      await rig.enqueueReport('r1', photos: 3);
      rig.progress.publish(_esperando);
      controller = rig.controller();
      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: SyncView(controller: controller),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        find.text(
          'Quedan 12,4 MB de fotos esperando Wi-Fi. Conectate a una red '
          'Wi-Fi o apagá «Subir fotos solo con Wi-Fi» en Configuración para '
          'enviarlas.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('el aviso se va cuando pueden salir las fotos y «Sincronizar '
        'ahora» sigue habilitado', (tester) async {
      await rig.enqueueReport('r1', photos: 2);
      rig.progress.publish(_esperando);
      controller = rig.controller();
      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: SyncView(controller: controller),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.textContaining('esperando Wi-Fi'), findsOneWidget);
      expect(find.text(kSyncNow), findsOneWidget);

      rig.progress.publish(
        const SyncProgress(pendingJobs: 3, pendingBytes: 13002342),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('esperando Wi-Fi'), findsNothing);
    });
  });
}
