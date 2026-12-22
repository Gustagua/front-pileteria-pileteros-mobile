// QA mobile#135: «Reintentar» después de una descarga que se quedó sin avance,
// con el `CacheManager` real (solo el transporte y el disco son dobles).

import 'dart:async';

// Solo para el doble: el cache manager escribe archivos de `package:file`.
// ignore: depend_on_referenced_packages
import 'package:file/file.dart' as f;
// ignore: depend_on_referenced_packages
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/cache/flutter_photo_image_cache.dart';
import 'package:gpg/infra/cache/stall_timeout_file_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _MemoryFiles implements FileSystem {
  final MemoryFileSystem _fs = MemoryFileSystem();

  @override
  Future<f.File> createFile(String name) async => _fs.file(name);
}

/// La primera descarga queda colgada (señal que se cae sin cerrar el
/// socket); las siguientes andan.
class _StallsOnce {
  final List<String> asked = [];
  final StreamController<List<int>> _stalled = StreamController<List<int>>();

  late final http.Client client = MockClient.streaming((request, _) async {
    asked.add(request.url.toString());
    return http.StreamedResponse(
      asked.length == 1 ? _stalled.stream : Stream.value([1, 2, 3]),
      200,
      contentLength: 3,
      headers: {'content-type': 'image/jpeg'},
    );
  });
}

void main() {
  test(
    'después de una descarga sin avance, el reintento baja la foto',
    () async {
      final transport = _StallsOnce();
      final cache = FlutterPhotoImageCache(
        manager: CacheManager(
          Config(
            'qa135',
            repo: NonStoringObjectProvider(),
            fileSystem: _MemoryFiles(),
            fileService: StallTimeoutFileService(
              stallTimeout: const Duration(milliseconds: 200),
              client: transport.client,
            ),
          ),
        ),
      );

      await expectLater(
        cache.download(url: 'https://firmado.test/1?firma=1', key: 'k'),
        throwsA(isA<TimeoutException>()),
      );

      final file = await cache.download(
        url: 'https://firmado.test/1?firma=2',
        key: 'k',
      );

      expect(transport.asked, hasLength(2));
      expect(file.path, isNotEmpty);
    },
  );
}
