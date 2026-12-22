// Fotos del detalle con link firmado (mobile#135): estados de la foto, avisos
// y casos límite.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/report_photo_loader.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gpg/domain/services/photo_url_signer.dart';
import 'package:gpg/presentation/features/reports/widgets/report_image_gallery.dart';
import 'package:gpg/presentation/features/reports/widgets/report_photo_view.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;

import 'photo_loader_fakes.dart';

ArchivableReportPhoto _photo(
  int n, {
  PhotoUploadState state = PhotoUploadState.vinculada,
  String? fotoId,
}) => ArchivableReportPhoto(
  id: n,
  url: state == PhotoUploadState.vinculada ? 'https://publica.test/$n.jpg' : '',
  uploadState: state,
  fotoId: fotoId,
);

const _offline = PhotoUrlException('sin_conexion', retryable: true);
const _denied = PhotoUrlException('sin_acceso', status: 403);

void main() {
  late FakeSigner signer;
  late FakeImageCache cache;
  late FakeLocalPhotos local;
  late ReportPhotoLoader loader;

  setUp(() {
    signer = FakeSigner()..sign5minutes(DateTime.now);
    cache = FakeImageCache();
    local = FakeLocalPhotos();
    loader = fakePhotoLoader(signer: signer, cache: cache, local: local);
  });

  Future<void> pump(
    WidgetTester tester,
    List<ReporteImagen> photos, {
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
            children: [ReportImageGallery(imagenes: photos, loader: loader)],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// Los archivos que se están mostrando.
  Iterable<String> shownFiles(WidgetTester tester) => tester
      .widgetList<Image>(find.byType(Image))
      .map((image) => (image.image as FileImage).file.path);

  Future<void> tapRetry(WidgetTester tester) async {
    await tester.tap(find.text('Reintentar'));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('cargando y después la foto descargada con el link firmado', (
    tester,
  ) async {
    final answer = Completer<SignedPhotoUrl>();
    signer.answer = (_) => answer.future;
    await pump(tester, [_photo(1)]);
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .semanticsLabel,
      kPhotoLoadingLabel,
    );

    answer.complete(const SignedPhotoUrl(url: 'https://firmado.test/1'));
    await tester.pump();
    await tester.pump();

    expect(shownFiles(tester), ['/cache-falsa/reporte_imagen_1.jpg']);
    expect(cache.downloadedUrls, ['https://firmado.test/1']);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('403: aviso sin «Reintentar» y sin el error crudo', (
    tester,
  ) async {
    signer.answer = (_) async => throw _denied;
    await pump(tester, [_photo(1)]);

    expect(
      find.text(
        'Esta foto no está disponible para tu usuario. Si la necesitás, '
        'consultá con tu supervisor.',
      ),
      findsOneWidget,
    );
    expect(find.text('Reintentar'), findsNothing);
    expect(find.textContaining('sin_acceso'), findsNothing);
    expect(find.textContaining('Exception'), findsNothing);
    expect(signer.asked, [1]);
  });

  testWidgets('401: pide iniciar sesión, sin «Reintentar»', (tester) async {
    signer.answer = (_) async =>
        throw const PhotoUrlException('sin_sesion', status: 401);
    await pump(tester, [_photo(1)]);

    expect(
      find.text('Tu sesión venció. Volvé a iniciar sesión para ver la foto.'),
      findsOneWidget,
    );
    expect(find.text('Reintentar'), findsNothing);
  });

  testWidgets('error del servidor: aviso de conexión con «Reintentar»', (
    tester,
  ) async {
    signer.answer = (_) async => throw const PhotoUrlException(
      'error_interno',
      status: 500,
      retryable: true,
    );
    await pump(tester, [_photo(1)]);

    expect(
      find.text(
        'No se pudo cargar la foto. Revisá la conexión y volvé a intentar.',
      ),
      findsOneWidget,
    );
    expect(find.text('Reintentar'), findsOneWidget);
  });

  testWidgets('otro rechazo definitivo: aviso sin «Reintentar»', (
    tester,
  ) async {
    signer.answer = (_) async =>
        throw const PhotoUrlException('origen_no_firmable', status: 422);
    await pump(tester, [_photo(1)]);

    expect(find.text(kPhotoLoadFailedLabel), findsOneWidget);
    expect(find.text('Reintentar'), findsNothing);
  });

  testWidgets('en la miniatura el aviso va como nombre accesible', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    signer.answer = (_) async => throw _denied;
    await pump(tester, [_photo(1), _photo(2)]);

    expect(
      find.bySemanticsLabel(RegExp('no está disponible para tu usuario')),
      findsWidgets,
    );
    semantics.dispose();
  });

  testWidgets('sin conexión y sin caché: aviso y «Reintentar» que anda', (
    tester,
  ) async {
    signer.answer = (_) async => throw _offline;
    await pump(tester, [_photo(1)]);
    expect(find.text(kPhotoConnectionFailedLabel), findsOneWidget);
    expect(shownFiles(tester), isEmpty);

    signer.sign5minutes(DateTime.now);
    await tapRetry(tester);

    expect(shownFiles(tester), hasLength(1));
    expect(find.text(kPhotoConnectionFailedLabel), findsNothing);
    // Tocar «Reintentar» no abre el zoom.
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('sin conexión con la foto en caché: se ve', (tester) async {
    cache.files['reporte_imagen_1'] = File('/cache-falsa/ya-vista.jpg');
    signer.answer = (_) async => throw _offline;

    await pump(tester, [_photo(1)]);

    expect(shownFiles(tester), ['/cache-falsa/ya-vista.jpg']);
    expect(signer.asked, isEmpty);
  });

  testWidgets('«Reintentar» que vuelve a fallar deja el botón activo', (
    tester,
  ) async {
    signer.answer = (_) async => throw _offline;
    await pump(tester, [_photo(1)]);

    await tapRetry(tester);
    await tapRetry(tester);

    expect(signer.asked, [1, 1, 1]);
    expect(find.text('Reintentar'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('doble toque en «Reintentar»: un solo pedido', (tester) async {
    signer.answer = (_) async => throw _offline;
    await pump(tester, [_photo(1)]);
    signer.answer = (_) => Completer<SignedPhotoUrl>().future;

    final button = find.text('Reintentar');
    await tester.tap(button);
    await tester.tap(button, warnIfMissed: false);
    await tester.pump();

    expect(signer.asked, [1, 1]);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('reintentar la grande también arregla la miniatura', (
    tester,
  ) async {
    signer.answer = (_) async => throw _offline;
    await pump(tester, [_photo(1), _photo(2)]);
    signer.sign5minutes(DateTime.now);

    await tapRetry(tester);
    await tester.pump();

    // Principal y miniatura de la foto 1.
    expect(
      shownFiles(tester).where((f) => f.contains('imagen_1')),
      hasLength(2),
    );
  });

  testWidgets('cambiar de foto muestra la que corresponde', (tester) async {
    await pump(tester, [_photo(1), _photo(2)]);
    expect(shownFiles(tester).first, contains('imagen_1'));

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    await tester.pump();

    expect(shownFiles(tester).first, contains('imagen_2'));
  });

  testWidgets('volver a entrar no vuelve a pedir lo ya visto', (tester) async {
    await pump(tester, [_photo(1)]);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));

    await pump(tester, [_photo(1)]);

    expect(signer.asked, [1]);
    expect(shownFiles(tester), hasLength(1));
  });

  testWidgets('salir con el pedido en curso no rompe nada', (tester) async {
    final answer = Completer<SignedPhotoUrl>();
    signer.answer = (_) => answer.future;
    await pump(tester, [_photo(1)]);

    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    answer.completeError(_offline);
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('en el zoom, sin conexión: aviso y «Reintentar»', (tester) async {
    signer.answer = (_) async => throw _offline;
    await pump(tester, [_photo(1)]);
    await tester.tap(find.text(kPhotoConnectionFailedLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    signer.sign5minutes(DateTime.now);
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Reintentar'),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(
      find.descendant(of: find.byType(Dialog), matching: find.byType(Image)),
      findsOneWidget,
    );
  });

  testWidgets('pendiente que está en el teléfono: del archivo, sin pedir', (
    tester,
  ) async {
    local.files['u1'] = File('/docs/u1.jpg');

    await pump(tester, [
      _photo(1, state: PhotoUploadState.pendiente, fotoId: 'u1'),
    ]);

    expect(shownFiles(tester), ['/docs/u1.jpg']);
    expect(signer.asked, isEmpty);
    expect(find.textContaining('Falta'), findsNothing);
  });

  testWidgets('pendientes sin archivo y descartadas: avisos, sin pedir', (
    tester,
  ) async {
    await pump(tester, [
      _photo(1, state: PhotoUploadState.pendiente, fotoId: 'u1'),
      _photo(2, state: PhotoUploadState.descartada, fotoId: 'u2'),
    ]);

    expect(find.text('Falta 1 de 1 foto'), findsOneWidget);
    expect(
      find.text(
        'Se va a ver acá cuando termine de subir. Abrí la app en el teléfono '
        'con el que se sacó.',
      ),
      findsOneWidget,
    );
    expect(find.text('1 foto no se pudo enviar'), findsOneWidget);
    expect(find.text('El reporte quedó sin esa foto.'), findsOneWidget);
    expect(find.text('Sin imágenes'), findsNothing);
    expect(shownFiles(tester), isEmpty);
    expect(signer.asked, isEmpty);
  });

  testWidgets('mezcla: el contador solo cuenta las que se ven', (tester) async {
    await pump(tester, [
      _photo(1),
      _photo(2, state: PhotoUploadState.pendiente),
      _photo(3, state: PhotoUploadState.pendiente),
      _photo(4, state: PhotoUploadState.descartada),
      _photo(5, state: PhotoUploadState.descartada),
    ]);

    expect(find.text('1 / 1'), findsOneWidget);
    expect(find.text('Faltan 2 de 3 fotos'), findsOneWidget);
    expect(
      find.text(
        'Se van a ver acá cuando terminen de subir. Abrí la app en el '
        'teléfono con el que se sacaron.',
      ),
      findsOneWidget,
    );
    expect(find.text('2 fotos no se pudieron enviar'), findsOneWidget);
    expect(find.text('El reporte quedó sin esas fotos.'), findsOneWidget);
    expect(signer.asked, [1]);
  });

  testWidgets('texto al 200 % en pantalla chica: sin desborde', (tester) async {
    signer.answer = (_) async => throw _offline;
    await pump(
      tester,
      [_photo(1), _photo(2, state: PhotoUploadState.pendiente)],
      textScale: 2,
      size: const Size(320, 640),
    );
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Reintentar'));
    await tester.pump();
    await tapRetry(tester);
    expect(signer.asked, [1, 1]);
  });

  testWidgets(
    'archivo que no es una imagen: se descarta y se ofrece reintentar',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('rota');
      addTearDown(() => dir.deleteSync(recursive: true));
      final broken = File('${dir.path}/rota.jpg')..writeAsBytesSync([1, 2, 3]);
      cache.files['reporte_imagen_1'] = broken;

      // La lectura y la decodificación del archivo son reales: fuera del reloj
      // falso.
      await tester.runAsync(() async {
        await pump(tester, [_photo(1)]);
        for (var i = 0; i < 20 && cache.removed.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      });
      await tester.pump();

      expect(cache.removed, ['reporte_imagen_1']);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(signer.asked, isEmpty);
    },
  );
}
