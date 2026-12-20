// QA de la galería del detalle del reporte con fotos archivadas
// (front-pileteria-pileteros-mobile#74, PR #85). Sin diseño versionado: se
// contrasta contra el texto literal de backend-supabase docs/ciclo-archivo-fotos.md
// y contra las convenciones de accesibilidad (contraste, solapes, texto 200 %).
//
// Con la variable QA_CAPTURAS=<carpeta> guarda además capturas PNG de cada
// estado (fuera del repo: `.dart_tool/` está ignorado).

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/impl/report_remote_datasource_impl.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gpg/presentation/features/reports/widgets/report_image_gallery.dart';
import 'package:gpg/presentation/features/reports/widgets/report_photo_view.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

ReporteImagen _activa(int n) => ArchivableReportPhoto(
  id: n,
  url: 'https://fotos.test/$n.jpg',
  archiveState: PhotoArchiveState.activa,
);

ReporteImagen _archivada(int n) => ArchivableReportPhoto(
  id: n,
  url: 'https://fotos.test/$n.jpg',
  archiveState: PhotoArchiveState.archivada,
);

final _capturaKey = GlobalKey();

Future<void> _bombear(
  WidgetTester tester,
  List<ReporteImagen> imagenes, {
  double textScale = 1,
  Size size = const Size(360, 780),
  bool oscuro = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: GustaguaTheme.light,
      darkTheme: GustaguaTheme.dark,
      themeMode: oscuro ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RepaintBoundary(
        key: _capturaKey,
        child: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [ReportImageGallery(imagenes: imagenes)],
          ),
        ),
      ),
    ),
  );
}

Future<void> _cargarFuentes() async {
  final raiz = Platform.environment['FLUTTER_ROOT'] ?? '/sdks/flutter';
  final ruta = '$raiz/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf';
  final archivo = File(ruta);
  if (!archivo.existsSync()) return;
  final loader = FontLoader('Roboto')
    ..addFont(Future.value(ByteData.view(archivo.readAsBytesSync().buffer)));
  await loader.load();
}

Future<void> _capturar(WidgetTester tester, String nombre) async {
  final carpeta = Platform.environment['QA_CAPTURAS'];
  if (carpeta == null) return;
  await tester.runAsync(() async {
    final boundary =
        _capturaKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(carpeta).createSync(recursive: true);
    File('$carpeta/$nombre.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Cajas reales de cada línea del texto (no la caja del widget `Text`, que
/// ocupa todo el ancho disponible aunque las líneas sean más cortas).
List<Rect> _lineasDe(WidgetTester tester, Finder texto) {
  final render = tester.renderObject<RenderParagraph>(
    find.descendant(of: texto, matching: find.byType(RichText)).first,
  );
  final cajas = render.getBoxesForSelection(
    TextSelection(
      baseOffset: 0,
      extentOffset: render.text.toPlainText().length,
    ),
  );
  return [
    for (final c in cajas)
      Rect.fromPoints(
        render.localToGlobal(Offset(c.left, c.top)),
        render.localToGlobal(Offset(c.right, c.bottom)),
      ),
  ];
}

double _luminancia(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contraste(Color a, Color b) {
  final la = _luminancia(a);
  final lb = _luminancia(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Color de [primer plano] (con su alfa) sobre [fondo] opaco.
Color _componer(Color primerPlano, Color fondo) =>
    Color.alphaBlend(primerPlano, fondo);

/// (ancho, escala de texto) en los que el rótulo de la foto archivada queda
/// bajo los botones ‹ › del detalle. Se saca la combinación al corregirlo.
final _combinacionesConSolape = <(double, double)>{
  (320.0, 2.0),
  (360.0, 1.3),
  (360.0, 1.5),
  (360.0, 2.0),
  (411.0, 1.5),
};

void main() {
  setUpAll(_cargarFuentes);

  group('contraste del cuadro «Foto archivada (histórico)»', () {
    for (final oscuro in [false, true]) {
      final tema = oscuro ? 'oscuro' : 'claro';

      testWidgets('texto principal, tema $tema: al menos 4,5:1', (
        tester,
      ) async {
        await _bombear(tester, [_archivada(1)], oscuro: oscuro);
        final texto = tester.widget<Text>(find.text(kArchivedPhotoLabel));
        final scheme = Theme.of(
          tester.element(find.text(kArchivedPhotoLabel)),
        ).colorScheme;
        final fondo = scheme.surfaceContainerHighest;
        final color = _componer(texto.style!.color!, fondo);
        expect(
          _contraste(color, fondo),
          greaterThanOrEqualTo(4.5),
          reason: 'texto $color sobre $fondo ($tema)',
        );
      });

      testWidgets(
        '${oscuro ? '' : 'QA #74: '}ícono de la miniatura, tema $tema: al menos 3:1',
        (tester) async {
          await _bombear(tester, [_activa(1), _archivada(2)], oscuro: oscuro);
          final scheme = Theme.of(
            tester.element(find.byType(ReportImageGallery)),
          ).colorScheme;
          final fondo = scheme.surfaceContainerHighest;
          // Miniatura no seleccionada: Opacity 0.6 sobre la tarjeta.
          final icono = tester.widget<Icon>(
            find.descendant(
              of: find.byType(ListView).last,
              matching: find.byIcon(Icons.inventory_2_outlined),
            ),
          );
          final glifo = _componer(icono.color!, fondo);
          final tarjeta = scheme.surface;
          final sobreTarjeta = _componer(
            glifo.withValues(alpha: 0.6),
            _componer(fondo.withValues(alpha: 0.6), tarjeta),
          );
          final fondoMiniatura = _componer(
            fondo.withValues(alpha: 0.6),
            tarjeta,
          );
          expect(
            _contraste(sobreTarjeta, fondoMiniatura),
            greaterThanOrEqualTo(3.0),
            reason: 'ícono $sobreTarjeta sobre $fondoMiniatura ($tema)',
          );
          // QA #74: ícono de la miniatura archivada sin seleccionar: 2,6:1 en
          // el tema claro (mínimo 3:1 para un gráfico que comunica el estado).
        },
        skip: !oscuro,
      );
    }
  });

  group('solapes y recortes (sin DOM: cajas de los widgets)', () {
    for (final ancho in [320.0, 360.0, 411.0]) {
      for (final escala in [1.0, 1.3, 1.5, 2.0]) {
        // QA #74: con texto grande el rótulo queda bajo los botones ‹ › (ver
        // la lista de combinaciones que fallan).
        final falla = _combinacionesConSolape.contains((ancho, escala));
        testWidgets(
          '${falla ? 'QA #74: ' : ''}el texto archivado no queda bajo los botones ‹ › (ancho $ancho, texto ${(escala * 100).round()} %)',
          (tester) async {
            await _bombear(
              tester,
              [_activa(1), _archivada(2), _activa(3)],
              textScale: escala,
              size: Size(ancho, 780),
            );
            await tester.tap(find.byIcon(Icons.chevron_right));
            await tester.pump();

            final lineas = _lineasDe(tester, find.text(kArchivedPhotoLabel));
            final botones = [
              tester.getRect(find.byIcon(Icons.chevron_left)),
              tester.getRect(find.byIcon(Icons.chevron_right)),
            ];
            // El botón mide 36 × 36 alrededor del ícono: se ensancha el rect.
            for (final b in botones) {
              final caja = Rect.fromCenter(
                center: b.center,
                width: 36,
                height: 36,
              );
              for (final linea in lineas) {
                expect(
                  caja.overlaps(linea),
                  isFalse,
                  reason: 'línea de texto $linea pisada por el botón $caja',
                );
              }
            }
            expect(tester.takeException(), isNull);
          },
          skip: falla,
        );
      }
    }

    testWidgets(
      'QA #74: texto 200 %, 320 px: el rótulo entero queda visible dentro del cuadro',
      (tester) async {
        await _bombear(
          tester,
          [_archivada(1), _archivada(2)],
          textScale: 2,
          size: const Size(320, 640),
        );
        // Si el contenido no entra, el cuadro scrollea: parte del rótulo queda
        // fuera de la vista sin que nada lo indique.
        final scrollable = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(ReportPhotoView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(
          scrollable.position.maxScrollExtent,
          0,
          reason: 'el rótulo del cuadro no entra y queda cortado',
        );
      },
      skip: true,
    ); // QA #74: con texto al 200 % el cuadro de 16:10 scrollea
  });

  group('accesibilidad de la galería', () {
    testWidgets('la foto archivada se anuncia con su rótulo', (tester) async {
      final handle = tester.ensureSemantics();
      await _bombear(tester, [_archivada(1)]);
      // El lector de pantalla lo lee junto con el contador («1 / 1»): un solo nodo.
      expect(
        find.bySemanticsLabel(RegExp(RegExp.escape(kArchivedPhotoLabel))),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets(
      'QA #74: los botones ‹ › miden al menos 44 × 44 (36 × 36, preexistente)',
      (tester) async {
        await _bombear(tester, [_activa(1), _activa(2)]);
        for (final icono in [Icons.chevron_left, Icons.chevron_right]) {
          final tamano = tester.getSize(
            find.ancestor(
              of: find.byIcon(icono),
              matching: find.byType(InkWell),
            ),
          );
          expect(
            math.min(tamano.width, tamano.height),
            greaterThanOrEqualTo(44),
            reason: 'objetivo de toque de $icono: $tamano',
          );
        }
      },
      skip: true,
    ); // QA #74: botones ‹ › de 36 × 36 (preexistente, movido tal cual del detalle): bajo el mínimo de toque

    testWidgets(
      'QA #74: los botones ‹ › tienen etiqueta para el lector de pantalla (preexistente)',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _bombear(tester, [_activa(1), _activa(2)]);
        final nodo = tester.getSemantics(
          find.ancestor(
            of: find.byIcon(Icons.chevron_right),
            matching: find.byType(InkWell),
          ),
        );
        expect(nodo.label.trim(), isNotEmpty);
        handle.dispose();
      },
      skip: true,
    ); // QA #74: botones ‹ › sin etiqueta semántica (preexistente, movido tal cual del detalle)

    testWidgets(
      'QA #74: el zoom: el botón cerrar tiene etiqueta (preexistente)',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _bombear(tester, [_activa(1), _archivada(2)]);
        await tester.tap(find.byType(ReportPhotoView).first);
        await tester.pump();
        final nodo = tester.getSemantics(find.byIcon(Icons.close));
        expect(nodo.label.trim(), isNotEmpty);
        handle.dispose();
      },
      skip: true,
    ); // QA #74: botón cerrar del zoom sin etiqueta (preexistente, movido tal cual del detalle)

    testWidgets('la foto archivada dentro del zoom conserva su rótulo', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _bombear(tester, [_activa(1), _archivada(2)]);
      await tester.tap(find.byType(ReportPhotoView).first);
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byIcon(Icons.chevron_right),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.bySemanticsLabel(RegExp(RegExp.escape(kArchivedPhotoLabel))),
        findsWidgets,
      );
      handle.dispose();
    });
  });

  group('casos límite', () {
    testWidgets(
      'del JSON del servidor a la pantalla: archivada sin pedir la imagen',
      (tester) async {
        final json = {
          'id': 7,
          'piscina_id': 2,
          'piletero_id': 'a1b2c3d4',
          'estado': 'bueno',
          'realizado_en': '2026-12-01T10:00:00Z',
          'created_at': '2026-12-01T10:00:00Z',
          'updated_at': '2026-12-01T10:00:00Z',
          'reporte_imagenes': [
            {
              'id': 1,
              'reporte_id': 7,
              'url': 'https://x.test/1.jpg',
              'estado_archivo': 'archivada',
            },
            {
              'id': 2,
              'reporte_id': 7,
              'url': 'https://x.test/2.jpg',
              'estado_archivo': 'activa',
            },
          ],
        };
        final reporte = ReportRemoteDataSourceImpl.withArchiveStates(
          Reporte.fromJson(json),
          json,
        );
        // Lo que hace la vista de detalle: pasa `imagenes` a la galería.
        await _bombear(tester, reporte.imagenes ?? const []);
        expect(find.text(kArchivedPhotoLabel), findsOneWidget);
        // Solo se pide la activa (principal no, miniatura sí): la archivada no.
        final pedidas = tester
            .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
            .map((w) => w.imageUrl);
        expect(pedidas, isNot(contains('https://x.test/1.jpg')));
      },
    );

    testWidgets(
      'un reporte que pasa por copyWithRelated (nombres) no pierde el estado de archivo',
      (tester) async {
        final json = {
          'id': 7,
          'piscina_id': 2,
          'piletero_id': 'a1b2c3d4',
          'estado': 'bueno',
          'realizado_en': '2026-12-01T10:00:00Z',
          'created_at': '2026-12-01T10:00:00Z',
          'updated_at': '2026-12-01T10:00:00Z',
          'reporte_imagenes': [
            {
              'id': 1,
              'reporte_id': 7,
              'url': 'https://x.test/1.jpg',
              'estado_archivo': 'archivada',
            },
          ],
        };
        final base = ReportRemoteDataSourceImpl.withArchiveStates(
          Reporte.fromJson(json),
          json,
        );
        // Lo que hace el repositorio con el reporte remoto (_resolveSingleReportNames).
        final conNombres = base.copyWithRelated(
          piscinaNombre: 'Piscina',
          cuentaNombre: 'Cuenta',
        );
        expect(isReportPhotoArchived(conNombres.imagenes!.single), isTrue);
      },
    );

    testWidgets(
      'estado de archivo desconocido o en mayúsculas cuenta como activa',
      (tester) async {
        expect(
          PhotoArchiveState.fromColumn('purgada'),
          PhotoArchiveState.activa,
        );
        expect(PhotoArchiveState.fromColumn(''), PhotoArchiveState.activa);
        expect(PhotoArchiveState.fromColumn(null), PhotoArchiveState.activa);
        expect(PhotoArchiveState.fromColumn(42), PhotoArchiveState.activa);
      },
    );

    testWidgets('url vacía en una foto archivada: igual muestra el cuadro', (
      tester,
    ) async {
      await _bombear(tester, [
        ArchivableReportPhoto(
          url: '',
          archiveState: PhotoArchiveState.archivada,
        ),
      ]);
      expect(find.text(kArchivedPhotoLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'abrir el zoom, volver y pasar a la archivada no deja el zoom abierto en una foto que no existe',
      (tester) async {
        await _bombear(tester, [_activa(1), _archivada(2), _activa(3)]);
        await tester.tap(find.byType(ReportPhotoView).first);
        await tester.pump();
        // Pasa a la archivada y cierra: la galería queda en 2 / 3.
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byIcon(Icons.chevron_right),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.byIcon(Icons.close));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(Dialog), findsNothing);
        expect(find.text('2 / 3'), findsOneWidget);
        expect(find.text(kArchivedPhotoLabel), findsOneWidget);
        // Sobre la archivada no hay zoom: ni ícono ni diálogo.
        expect(find.byIcon(Icons.zoom_in), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('la tira de miniaturas con muchas archivadas no desborda', (
      tester,
    ) async {
      await _bombear(tester, [
        for (var i = 1; i <= 40; i++) _archivada(i),
      ], size: const Size(320, 640));
      expect(tester.takeException(), isNull);
    });
  });

  group('capturas (solo con QA_CAPTURAS)', () {
    // Solo se registran si se pidió una carpeta de capturas.
    if (Platform.environment['QA_CAPTURAS'] == null) return;

    final casos = <String, ({List<ReporteImagen> fotos, int siguiente})>{
      'archivada-sola': (fotos: [_archivada(1)], siguiente: 0),
      'mezcla-activa': (
        fotos: [_activa(1), _archivada(2), _activa(3)],
        siguiente: 0,
      ),
      'mezcla-archivada': (
        fotos: [_activa(1), _archivada(2), _activa(3)],
        siguiente: 1,
      ),
      'todas-archivadas': (
        fotos: [for (var i = 1; i <= 6; i++) _archivada(i)],
        siguiente: 2,
      ),
    };
    for (final entrada in casos.entries) {
      for (final oscuro in [false, true]) {
        for (final (ancho, escala) in [
          (360.0, 1.0),
          (320.0, 1.3),
          (320.0, 2.0),
        ]) {
          testWidgets(
            '${entrada.key} ${oscuro ? 'oscuro' : 'claro'} ${ancho.round()}px ${(escala * 100).round()}%',
            (tester) async {
              await _bombear(
                tester,
                entrada.value.fotos,
                oscuro: oscuro,
                size: Size(ancho, 600),
                textScale: escala,
              );
              for (var i = 0; i < entrada.value.siguiente; i++) {
                await tester.tap(find.byIcon(Icons.chevron_right));
                await tester.pump();
              }
              await _capturar(
                tester,
                '${entrada.key}-${oscuro ? 'oscuro' : 'claro'}-${ancho.round()}-${(escala * 100).round()}',
              );
            },
          );
        }
      }
    }
  });
}
