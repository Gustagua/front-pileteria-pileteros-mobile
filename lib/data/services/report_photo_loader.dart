import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;
import 'package:path/path.dart' as p;

import '../../domain/entities/report_photo.dart';
import '../../domain/services/photo_url_signer.dart';
import '../../domain/services/report_photo_files.dart';

/// Consigue el archivo con el que se muestra una foto de un reporte, en este
/// orden:
///
/// 1. el archivo que todavía está en el teléfono;
/// 2. la copia en caché (clave = id de la foto, así se ve sin conexión);
/// 3. la descarga con un link firmado pedido a `sign-read` (ADR-009). La URL
///    guardada en la fila nunca se usa.
///
/// - El link se guarda en memoria mientras sirve y se vuelve a pedir al vencer.
///   Si la descarga falla, se pide uno nuevo y se reintenta una vez.
/// - Dos pedidos de la misma foto comparten un solo trabajo.
/// - Un pedido que falla no deja nada guardado: el próximo vuelve a intentar.
class ReportPhotoLoader {
  ReportPhotoLoader({
    required PhotoUrlSigner signer,
    required PhotoImageCache cache,
    LocalPhotoFiles? localFiles,
    DateTime Function()? now,
    this.renewMargin = const Duration(seconds: 30),
  }) : _signer = signer,
       _cache = cache,
       _localFiles = localFiles,
       _now = now ?? DateTime.now;

  final PhotoUrlSigner _signer;
  final PhotoImageCache _cache;
  final LocalPhotoFiles? _localFiles;
  final DateTime Function() _now;

  /// Cuánto antes del vencimiento se pide un link nuevo.
  final Duration renewMargin;

  final Map<int, SignedPhotoUrl> _links = {};
  final Map<String, Future<File>> _inFlight = {};
  final StreamController<String> _downloaded =
      StreamController<String>.broadcast();

  /// Claves de las fotos que se acaban de descargar: una vista que había
  /// fallado con la misma foto puede volver a intentar.
  Stream<String> get downloaded => _downloaded.stream;

  /// Clave de caché de [photo]: su id.
  static String cacheKeyOf(ReporteImagen photo) => 'reporte_imagen_${photo.id}';

  /// El archivo de [photo] que sigue en el teléfono, o `null`.
  Future<File?> localFile(ReporteImagen photo) async {
    // Una foto que viene del borrador trae su ruta en vez de una URL.
    final url = photo.url;
    if (url.isNotEmpty && !url.contains('://') && p.isAbsolute(url)) {
      final file = File(url);
      return await file.exists() ? file : null;
    }
    final photoId = photo is ArchivableReportPhoto ? photo.fotoId : null;
    if (photoId == null) return null;
    try {
      return await _localFiles?.find(photoId);
    } catch (_) {
      // No poder leer la cola no impide ver la foto del servidor.
      return null;
    }
  }

  /// El archivo para mostrar [photo]. Lanza [PhotoUrlException] si el
  /// servidor no da el link, o el error de la descarga.
  ///
  /// Con [useLocal] en `false` saltea el archivo del teléfono (no se pudo
  /// leer como imagen).
  Future<File> load(ReporteImagen photo, {bool useLocal = true}) async {
    if (useLocal) {
      final local = await localFile(photo);
      if (local != null) return local;
    }
    final id = photo.id;
    // Sin id no hay nada que pedir: el servidor no firma URLs de la app.
    if (id == null) throw const PhotoUrlException('foto_sin_id');

    final key = cacheKeyOf(photo);
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final request = _fromServer(id, key);
    _inFlight[key] = request;
    // Se quita también si falla: nada queda «cargando» para siempre.
    unawaited(
      request.then<void>((_) {}, onError: (_) {}).whenComplete(() {
        if (identical(_inFlight[key], request)) _inFlight.remove(key);
      }),
    );
    return request;
  }

  /// Descarta lo guardado de [photo] (el archivo no se pudo leer).
  Future<void> discard(ReporteImagen photo) async {
    _links.remove(photo.id);
    try {
      await _cache.remove(cacheKeyOf(photo));
    } catch (_) {
      // Si no se puede borrar, el reintento vuelve a fallar y se avisa.
    }
  }

  Future<File> _fromServer(int id, String key) async {
    final cached = await _lookup(key);
    if (cached != null) return cached;

    File file;
    try {
      file = await _download(id, key);
    } on PhotoUrlException {
      rethrow;
    } on TimeoutException {
      rethrow;
    } catch (_) {
      // El link pudo vencer antes de usarse: uno nuevo, una sola vez.
      _links.remove(id);
      file = await _download(id, key);
    }
    _downloaded.add(key);
    return file;
  }

  Future<File?> _lookup(String key) async {
    try {
      return await _cache.lookup(key);
    } catch (_) {
      return null;
    }
  }

  Future<File> _download(int id, String key) async {
    var link = _links[id];
    final expiresAt = link?.expiresAt;
    final expired =
        expiresAt != null && !_now().isBefore(expiresAt.subtract(renewMargin));
    if (link == null || expired) {
      link = await _signer.sign(id);
      _links[id] = link;
    }
    return _cache.download(url: link.url, key: key);
  }
}
