import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../domain/services/report_photo_files.dart';
import 'stall_timeout_file_service.dart';

/// [PhotoImageCache] sobre `flutter_cache_manager`.
///
/// Una descarga trabada la corta [StallTimeoutFileService].
class FlutterPhotoImageCache implements PhotoImageCache {
  FlutterPhotoImageCache({BaseCacheManager? manager}) : _injected = manager;

  /// Nombre de la caché en disco.
  static const String cacheName = 'reportPhotos';

  final BaseCacheManager? _injected;

  /// Perezoso: el real usa plugins, que no están en los tests.
  late final BaseCacheManager _manager =
      _injected ??
      CacheManager(Config(cacheName, fileService: StallTimeoutFileService()));

  @override
  Future<File?> lookup(String key) async {
    final info = await _manager.getFileFromCache(key);
    return info == null ? null : File(info.file.path);
  }

  @override
  Future<File> download({required String url, required String key}) async {
    final responses = _manager.getFileStream(url, key: key, withProgress: true);
    await for (final response in responses) {
      if (response is FileInfo) return File(response.file.path);
    }
    throw StateError('la descarga de la foto terminó sin archivo');
  }

  @override
  Future<void> remove(String key) => _manager.removeFile(key);
}
