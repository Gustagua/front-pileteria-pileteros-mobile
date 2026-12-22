// De dónde sale cada foto de un reporte (mobile#135).

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/report_photo_loader.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gpg/domain/services/photo_url_signer.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;

import '../../presentation/features/reports/photo_loader_fakes.dart';

ReporteImagen _photo({int? id = 7, String? fotoId}) => ArchivableReportPhoto(
  id: id,
  url: 'https://publica.test/vieja.jpg',
  fotoId: fotoId,
);

void main() {
  late FakeSigner signer;
  late FakeImageCache cache;
  late FakeLocalPhotos local;
  late DateTime now;

  ReportPhotoLoader loader() => fakePhotoLoader(
    signer: signer,
    cache: cache,
    local: local,
    now: () => now,
  );

  setUp(() {
    now = DateTime.utc(2026, 12, 22, 12);
    signer = FakeSigner()..sign5minutes(() => now);
    cache = FakeImageCache();
    local = FakeLocalPhotos();
  });

  test(
    'link vigente: descarga con el link firmado y la clave es el id',
    () async {
      final file = await loader().load(_photo());

      expect(signer.asked, [7]);
      expect(cache.downloadedUrls, ['https://firmado.test/7?firma=1']);
      expect(cache.files.keys, ['reporte_imagen_7']);
      expect(file.path, endsWith('reporte_imagen_7.jpg'));
    },
  );

  test(
    'foto ya vista, sin conexión: sale de la caché sin pedir nada',
    () async {
      final subject = loader();
      await subject.load(_photo());
      signer.answer = (_) async =>
          throw const PhotoUrlException('sin_conexion', retryable: true);

      final file = await subject.load(_photo());

      expect(file.path, endsWith('reporte_imagen_7.jpg'));
      expect(signer.asked, [7]);
    },
  );

  test(
    'sin conexión y sin caché: falla y el próximo intento vuelve a pedir',
    () async {
      final subject = loader();
      signer.answer = (_) async =>
          throw const PhotoUrlException('sin_conexion', retryable: true);
      await expectLater(
        subject.load(_photo()),
        throwsA(isA<PhotoUrlException>()),
      );
      expect(cache.downloadedUrls, isEmpty);

      signer.sign5minutes(() => now);
      await subject.load(_photo());

      expect(signer.asked, [7, 7]);
    },
  );

  test('403: no descarga ni usa la URL guardada', () async {
    signer.answer = (_) async =>
        throw const PhotoUrlException('sin_acceso', status: 403);

    await expectLater(
      loader().load(_photo()),
      throwsA(isA<PhotoUrlException>()),
    );

    expect(signer.asked, [7]);
    expect(cache.downloadedUrls, isEmpty);
  });

  test('link vencido: se pide otro', () async {
    final subject = loader();
    await subject.load(_photo());
    cache.files.clear();
    now = now.add(const Duration(minutes: 6));

    await subject.load(_photo());

    expect(cache.downloadedUrls.last, 'https://firmado.test/7?firma=2');
  });

  test('link todavía vigente: se reusa', () async {
    final subject = loader();
    await subject.load(_photo());
    cache.files.clear();
    now = now.add(const Duration(minutes: 1));

    await subject.load(_photo());

    expect(signer.asked, [7]);
  });

  test('la descarga falla una vez: link nuevo y se reintenta', () async {
    var calls = 0;
    cache.onDownload = (url, key) async => ++calls == 1
        ? throw const HttpException('403 vencido')
        : File('/x.jpg');

    expect((await loader().load(_photo())).path, '/x.jpg');
    expect(cache.downloadedUrls, [
      'https://firmado.test/7?firma=1',
      'https://firmado.test/7?firma=2',
    ]);
  });

  test('la descarga falla dos veces: se rinde, sin bucle', () async {
    cache.onDownload = (_, _) async => throw const HttpException('caído');

    await expectLater(loader().load(_photo()), throwsA(isA<HttpException>()));

    expect(signer.asked, [7, 7]);
    expect(cache.downloadedUrls, hasLength(2));
  });

  test('dos pedidos juntos comparten uno', () async {
    final answer = Completer<SignedPhotoUrl>();
    signer.answer = (_) => answer.future;
    final subject = loader();

    final both = [subject.load(_photo()), subject.load(_photo())];
    await pumpEventQueue();
    answer.complete(const SignedPhotoUrl(url: 'https://firmado.test/7'));
    await Future.wait(both);

    expect(signer.asked, [7]);
    expect(cache.downloadedUrls, hasLength(1));
  });

  test('todavía en el teléfono: el archivo local, sin red', () async {
    local.files['uuid-1'] = File('/docs/foto.jpg');

    final file = await loader().load(_photo(fotoId: 'uuid-1'));

    expect(file.path, '/docs/foto.jpg');
    expect(signer.asked, isEmpty);
  });

  test(
    'una foto del borrador (ruta en vez de URL) se ve del archivo',
    () async {
      final dir = await Directory.systemTemp.createTemp('foto');
      addTearDown(() => dir.delete(recursive: true));
      final file = await File('${dir.path}/a.jpg').writeAsBytes([1]);

      // El id de un borrador es un índice: nunca se le pide al servidor.
      final loaded = await loader().load(ReporteImagen(id: 0, url: file.path));

      expect(loaded.path, file.path);
      expect(signer.asked, isEmpty);
    },
  );

  test('sin id no se firma nada', () async {
    await expectLater(
      loader().load(_photo(id: null)),
      throwsA(isA<PhotoUrlException>()),
    );
    expect(signer.asked, isEmpty);
  });
}
