import 'dart:io';

/// La caché en disco de las fotos de reportes.
///
/// La clave es la foto (su id), no el link: el link es firmado y cambia cada
/// vez, así que una foto ya vista se sigue viendo sin conexión.
abstract interface class PhotoImageCache {
  /// El archivo guardado con [key], o `null`.
  Future<File?> lookup(String key);

  /// Descarga [url] y la guarda con [key].
  Future<File> download({required String url, required String key});

  /// Saca de la caché lo guardado con [key].
  Future<void> remove(String key);
}

/// Las fotos que todavía están en el teléfono.
abstract interface class LocalPhotoFiles {
  /// El archivo de la foto `reporte_imagenes.foto_id`, o `null`.
  Future<File?> find(String photoId);
}
