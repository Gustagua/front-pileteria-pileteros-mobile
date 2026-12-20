// Galería de fotos del detalle del reporte con fotos archivadas
// (front-pileteria-pileteros-mobile#74). Sin diseño versionado: el texto
// «Foto archivada (histórico)» sale de backend-supabase docs/ciclo-archivo-fotos.md.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gpg/presentation/features/reports/widgets/report_image_gallery.dart';
import 'package:gpg/presentation/features/reports/widgets/report_photo_view.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;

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

Future<void> _bombear(
  WidgetTester tester,
  List<ReporteImagen> imagenes, {
  double textScale = 1,
  Size size = const Size(360, 780),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [ReportImageGallery(imagenes: imagenes)],
        ),
      ),
    ),
  );
}

/// Las fotos que se pidieron a la red.
Iterable<String> _pedidas(WidgetTester tester) => tester
    .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
    .map((w) => w.imageUrl);

void main() {
  testWidgets('foto archivada: muestra el cuadro y no pide la imagen', (
    tester,
  ) async {
    await _bombear(tester, [_archivada(1)]);

    expect(find.text(kArchivedPhotoLabel), findsOneWidget);
    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(find.byIcon(Icons.broken_image), findsNothing);
    expect(find.text('1 / 1'), findsOneWidget);
  });

  testWidgets('el texto es literal «Foto archivada (histórico)»', (
    tester,
  ) async {
    await _bombear(tester, [_archivada(1)]);
    expect(find.text('Foto archivada (histórico)'), findsOneWidget);
  });

  testWidgets('foto activa: pide la imagen y no muestra el cuadro', (
    tester,
  ) async {
    await _bombear(tester, [_activa(1)]);

    expect(_pedidas(tester), ['https://fotos.test/1.jpg']);
    expect(find.text(kArchivedPhotoLabel), findsNothing);
  });

  testWidgets('recomprimida se muestra como activa', (tester) async {
    await _bombear(tester, [
      ArchivableReportPhoto(
        url: 'https://fotos.test/r.jpg',
        archiveState: PhotoArchiveState.recomprimida,
      ),
    ]);
    expect(_pedidas(tester), ['https://fotos.test/r.jpg']);
    expect(find.text(kArchivedPhotoLabel), findsNothing);
  });

  testWidgets('una foto común (sin estado de archivo) se muestra como activa', (
    tester,
  ) async {
    await _bombear(tester, [ReporteImagen(url: 'https://fotos.test/z.jpg')]);
    expect(_pedidas(tester), ['https://fotos.test/z.jpg']);
  });

  testWidgets(
    'mezcla: la miniatura archivada no pide red y al elegirla se ve el cuadro',
    (tester) async {
      await _bombear(tester, [_activa(1), _archivada(2), _activa(3)]);

      // Principal (1) + miniaturas (1 y 3); la archivada (2) no se pide.
      expect(
        _pedidas(tester),
        unorderedEquals([
          'https://fotos.test/1.jpg',
          'https://fotos.test/1.jpg',
          'https://fotos.test/3.jpg',
        ]),
      );
      expect(find.text(kArchivedPhotoLabel), findsNothing);

      // Siguiente: la principal pasa a ser la archivada.
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();

      expect(find.text(kArchivedPhotoLabel), findsOneWidget);
      expect(find.text('2 / 3'), findsOneWidget);
      expect(_pedidas(tester).where((u) => u.endsWith('/2.jpg')), isEmpty);
      // La miniatura archivada tiene su rótulo para accesibilidad.
      expect(find.bySemanticsLabel(kArchivedPhotoLabel), findsWidgets);
    },
  );

  testWidgets('tocar una foto archivada no abre el zoom', (tester) async {
    await _bombear(tester, [_archivada(1), _activa(2)]);

    await tester.tap(find.text(kArchivedPhotoLabel));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(Dialog), findsNothing);
    expect(find.byIcon(Icons.zoom_in), findsNothing);
  });

  testWidgets('tocar una foto activa abre el zoom y se cierra', (tester) async {
    await _bombear(tester, [_activa(1), _archivada(2)]);
    expect(find.byIcon(Icons.zoom_in), findsOneWidget);

    await tester.tap(find.byType(ReportPhotoView).first);
    await tester.pump();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('en el zoom, pasar a una foto archivada muestra el cuadro', (
    tester,
  ) async {
    await _bombear(tester, [_activa(1), _archivada(2)]);
    await tester.tap(find.byType(ReportPhotoView).first);
    await tester.pump();

    expect(find.text(kArchivedPhotoLabel), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byIcon(Icons.chevron_right),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text(kArchivedPhotoLabel),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('dos toques seguidos en «siguiente» no pasan del último', (
    tester,
  ) async {
    await _bombear(tester, [_activa(1), _archivada(2)]);

    final siguiente = find.byIcon(Icons.chevron_right);
    await tester.tap(siguiente);
    await tester.tap(siguiente);
    await tester.pump();

    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text(kArchivedPhotoLabel), findsOneWidget);
  });

  testWidgets('todas archivadas: el cuadro y ninguna petición de red', (
    tester,
  ) async {
    await _bombear(tester, [for (var i = 1; i <= 6; i++) _archivada(i)]);

    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(find.text(kArchivedPhotoLabel), findsOneWidget); // solo la principal
    expect(find.text('1 / 6'), findsOneWidget);
  });

  testWidgets('lista larga: avanzar hasta el final no falla', (tester) async {
    await _bombear(tester, [
      for (var i = 1; i <= 30; i++) i.isEven ? _archivada(i) : _activa(i),
    ]);

    for (var i = 0; i < 29; i++) {
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();
    }
    expect(find.text('30 / 30'), findsOneWidget);
    expect(find.text(kArchivedPhotoLabel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reentrar: una galería nueva arranca en la primera foto', (
    tester,
  ) async {
    await _bombear(tester, [_activa(1), _archivada(2)]);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    expect(find.text('2 / 2'), findsOneWidget);

    // Salir y volver a entrar = otra instancia.
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    await _bombear(tester, [_activa(1), _archivada(2)]);

    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text(kArchivedPhotoLabel), findsNothing);
  });

  testWidgets('si la lista se acorta (recarga) el índice no queda fuera', (
    tester,
  ) async {
    await _bombear(tester, [_activa(1), _activa(2), _archivada(3)]);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    expect(find.text('3 / 3'), findsOneWidget);

    await _bombear(tester, [_archivada(9)]);
    expect(find.text('1 / 1'), findsOneWidget);
    expect(find.text(kArchivedPhotoLabel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sin fotos: «Sin imágenes»', (tester) async {
    await _bombear(tester, const []);
    expect(find.text('Sin imágenes'), findsOneWidget);
    expect(find.text(kArchivedPhotoLabel), findsNothing);
  });

  testWidgets('texto al 200 % en pantalla chica: sin desborde', (tester) async {
    await _bombear(
      tester,
      [_archivada(1), _archivada(2)],
      textScale: 2,
      size: const Size(320, 640),
    );

    expect(find.text(kArchivedPhotoLabel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
