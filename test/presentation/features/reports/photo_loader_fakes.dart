// Dobles de las fotos de reportes: firmador, caché en disco y archivos del
// teléfono.

import 'dart:async';
import 'dart:io';

import 'package:gpg/data/services/report_photo_loader.dart';
import 'package:gpg/domain/services/photo_url_signer.dart';
import 'package:gpg/domain/services/report_photo_files.dart';

/// Sin respuesta preparada, el pedido queda en curso para siempre.
class FakeSigner implements PhotoUrlSigner {
  /// Ids pedidos, en orden.
  final List<int> asked = [];

  Future<SignedPhotoUrl> Function(int id)? answer;

  @override
  Future<SignedPhotoUrl> sign(int photoId) {
    asked.add(photoId);
    return answer?.call(photoId) ?? Completer<SignedPhotoUrl>().future;
  }

  /// Contesta un link distinto en cada pedido, con vencimiento.
  void sign5minutes(DateTime Function() now) {
    var n = 0;
    answer = (id) async => SignedPhotoUrl(
      url: 'https://firmado.test/$id?firma=${++n}',
      expiresAt: now().add(const Duration(minutes: 5)),
    );
  }
}

class FakeImageCache implements PhotoImageCache {
  final Map<String, File> files = {};
  final List<String> downloadedUrls = [];
  final List<String> removed = [];

  /// Qué hace cada descarga; por defecto guarda `<clave>.jpg`.
  Future<File> Function(String url, String key)? onDownload;

  @override
  Future<File?> lookup(String key) async => files[key];

  @override
  Future<File> download({required String url, required String key}) async {
    downloadedUrls.add(url);
    final file =
        await (onDownload?.call(url, key) ??
            Future.value(File('/cache-falsa/$key.jpg')));
    files[key] = file;
    return file;
  }

  @override
  Future<void> remove(String key) async {
    removed.add(key);
    files.remove(key);
  }
}

class FakeLocalPhotos implements LocalPhotoFiles {
  final Map<String, File> files = {};

  @override
  Future<File?> find(String photoId) async => files[photoId];
}

ReportPhotoLoader fakePhotoLoader({
  FakeSigner? signer,
  FakeImageCache? cache,
  FakeLocalPhotos? local,
  DateTime Function()? now,
}) => ReportPhotoLoader(
  signer: signer ?? FakeSigner(),
  cache: cache ?? FakeImageCache(),
  localFiles: local ?? FakeLocalPhotos(),
  now: now,
);
