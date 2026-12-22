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

class _MemoryFiles implements FileSystem {
  final MemoryFileSystem _fs = MemoryFileSystem();

  @override
  Future<f.File> createFile(String name) async => _fs.file(name);
}

class _Response implements FileServiceResponse {
  _Response(this.content);

  @override
  final Stream<List<int>> content;

  @override
  int? get contentLength => 3;

  @override
  int get statusCode => 200;

  @override
  DateTime get validTill => DateTime.now().add(const Duration(days: 1));

  @override
  String? get eTag => null;

  @override
  String get fileExtension => '.jpg';
}

/// La primera descarga queda colgada (señal que se cae sin cerrar el
/// socket); las siguientes andan.
class _StallsOnce extends FileService {
  final List<String> asked = [];
  final StreamController<List<int>> _stalled = StreamController<List<int>>();

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    asked.add(url);
    return _Response(
      asked.length == 1 ? _stalled.stream : Stream.value([1, 2, 3]),
    );
  }
}

void main() {
  test(
    'después de una descarga sin avance, el reintento baja la foto',
    () async {
      final service = _StallsOnce();
      final cache = FlutterPhotoImageCache(
        manager: CacheManager(
          Config(
            'qa135',
            repo: NonStoringObjectProvider(),
            fileSystem: _MemoryFiles(),
            fileService: service,
          ),
        ),
        stallTimeout: const Duration(milliseconds: 200),
      );

      await expectLater(
        cache.download(url: 'https://firmado.test/1?firma=1', key: 'k'),
        throwsA(isA<TimeoutException>()),
      );

      final file = await cache.download(
        url: 'https://firmado.test/1?firma=2',
        key: 'k',
      );

      expect(service.asked, hasLength(2));
      expect(file.path, isNotEmpty);
    },
    skip:
        'QA #135: tras una descarga sin avance, «Reintentar» se engancha al '
        'pedido colgado y no baja con el link nuevo',
  );
}
