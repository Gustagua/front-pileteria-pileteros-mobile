import 'dart:async';

// Solo para el doble: el cache manager entrega archivos de `package:file`.
// ignore: depend_on_referenced_packages
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/cache/flutter_photo_image_cache.dart';
import 'package:mocktail/mocktail.dart';

class _Manager extends Mock implements BaseCacheManager {}

void main() {
  late _Manager manager;
  late FlutterPhotoImageCache cache;

  FileInfo info(String url) => FileInfo(
    MemoryFileSystem().file('/cache/foto.jpg'),
    FileSource.Cache,
    DateTime(2026),
    url,
  );

  setUp(() {
    manager = _Manager();
    cache = FlutterPhotoImageCache(
      manager: manager,
      stallTimeout: const Duration(milliseconds: 50),
    );
  });

  test('busca y saca por la clave de la foto', () async {
    when(
      () => manager.getFileFromCache('reporte_imagen_1'),
    ).thenAnswer((_) async => info('u'));
    when(() => manager.removeFile('reporte_imagen_1')).thenAnswer((_) async {});

    expect((await cache.lookup('reporte_imagen_1'))!.path, '/cache/foto.jpg');
    await cache.remove('reporte_imagen_1');
    verify(() => manager.removeFile('reporte_imagen_1')).called(1);
  });

  test('descarga el link y lo guarda con la clave, no con el link', () async {
    when(
      () => manager.getFileStream(
        'https://firmado',
        key: 'reporte_imagen_1',
        withProgress: true,
      ),
    ).thenAnswer(
      (_) => Stream.fromIterable([
        const DownloadProgress('https://firmado', 10, 5),
        info('https://firmado'),
      ]),
    );

    final file = await cache.download(
      url: 'https://firmado',
      key: 'reporte_imagen_1',
    );

    expect(file.path, '/cache/foto.jpg');
  });

  test('una descarga sin avance termina en error', () async {
    final stalled = StreamController<FileResponse>();
    addTearDown(stalled.close);
    when(
      () => manager.getFileStream(
        any(),
        key: any(named: 'key'),
        withProgress: true,
      ),
    ).thenAnswer((_) => stalled.stream);

    await expectLater(
      cache.download(url: 'https://firmado', key: 'k'),
      throwsA(isA<TimeoutException>()),
    );
  });
}
