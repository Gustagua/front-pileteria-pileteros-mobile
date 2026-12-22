// Una descarga trabada no deja la foto tomada: con el CacheManager real contra
// un servidor real, el reintento vuelve a pedir.

import 'dart:async';
import 'dart:io';

// Solo para el test: el cache manager guarda en archivos de `package:file`.
// ignore: depend_on_referenced_packages
import 'package:file/file.dart' as pkg;
// ignore: depend_on_referenced_packages
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/cache/flutter_photo_image_cache.dart';
import 'package:gpg/infra/cache/stall_timeout_file_service.dart';

class _MemoryFiles implements FileSystem {
  final MemoryFileSystem fs = MemoryFileSystem();

  @override
  Future<pkg.File> createFile(String name) async => fs.file('/$name');
}

/// Cómo se traba el primer pedido.
enum _Stall { headers, body }

void main() {
  const body = [1, 2, 3, 4, 5, 6, 7, 8];
  late HttpServer server;
  late CacheManager manager;
  late FlutterPhotoImageCache cache;
  var requests = 0;

  Future<void> start(_Stall stall) async {
    requests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final first = ++requests == 1;
      if (first && stall == _Stall.headers) return;
      final response = request.response
        ..bufferOutput = false
        ..contentLength = body.length
        ..headers.contentType = ContentType('image', 'jpeg');
      response.add(first ? body.sublist(0, 4) : body);
      if (first) {
        await response.flush();
        return;
      }
      await response.close();
    });
    final service = StallTimeoutFileService(
      stallTimeout: const Duration(milliseconds: 300),
    )..concurrentFetches = 1;
    manager = CacheManager(
      Config(
        'test',
        fileService: service,
        fileSystem: _MemoryFiles(),
        repo: NonStoringObjectProvider(),
      ),
    );
    cache = FlutterPhotoImageCache(manager: manager);
    addTearDown(() async {
      await manager.dispose();
      await server.close(force: true);
    });
  }

  Future<void> download() => cache
      .download(url: 'http://127.0.0.1:${server.port}/f', key: 'foto')
      .timeout(const Duration(seconds: 10), onTimeout: () => fail('colgada'));

  for (final stall in _Stall.values) {
    test(
      'trabada en ${stall.name}: falla y el reintento pide de nuevo',
      () async {
        await start(stall);

        await expectLater(download(), throwsA(isA<TimeoutException>()));
        await download();

        // La clave y el único cupo quedaron libres.
        expect(requests, 2);
      },
    );
  }
}
