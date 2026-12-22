import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../domain/services/report_photo_files.dart';

/// [PhotoImageCache] sobre `flutter_cache_manager`.
class FlutterPhotoImageCache implements PhotoImageCache {
  FlutterPhotoImageCache({
    BaseCacheManager? manager,
    this.stallTimeout = const Duration(seconds: 30),
  }) : _injected = manager;

  final BaseCacheManager? _injected;

  /// Perezoso: el real usa plugins, que no están en los tests.
  late final BaseCacheManager _manager = _injected ?? DefaultCacheManager();

  /// Tiempo máximo **sin avance** de una descarga (las fotos son pesadas y la
  /// señal puede ser mala: no se limita la duración total).
  final Duration stallTimeout;

  @override
  Future<File?> lookup(String key) async {
    final info = await _manager.getFileFromCache(key);
    return info == null ? null : File(info.file.path);
  }

  @override
  Future<File> download({required String url, required String key}) async {
    final responses = _manager
        .getFileStream(url, key: key, withProgress: true)
        .timeout(stallTimeout);
    await for (final response in responses) {
      if (response is FileInfo) return File(response.file.path);
    }
    throw StateError('la descarga de la foto terminó sin archivo');
  }

  @override
  Future<void> remove(String key) => _manager.removeFile(key);
}
