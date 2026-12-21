// lib/infra/sync/adapters/photo_job_payload.dart
//
// Lo que un trabajo de foto lleva en su `payload` (SYNC-23, mobile#67) y cómo
// se guarda la ruta del archivo: RELATIVA a la carpeta de documentos de la app
// y no absoluta (D-27). En iOS la ruta del contenedor puede cambiar entre
// versiones de la app; con una ruta absoluta el archivo «desaparecía» y la foto
// se daba por perdida.

import 'package:path/path.dart' as p;

/// Los datos que el trabajo guardó **al capturar** la foto. Con ellos se pide
/// la firma a `sign-upload` sin abrir el archivo (si el servidor ya la tiene,
/// la foto queda hecha aunque el archivo ya no esté: T-26).
final class PhotoJobPayload {
  PhotoJobPayload({
    required this.photoId,
    required this.reportLocalId,
    required this.relativePath,
    required this.bytes,
    required this.mimeType,
    this.discard = false,
  }) {
    if (photoId.isEmpty) {
      throw const FormatException('foto sin id');
    }
    if (reportLocalId.isEmpty) {
      throw const FormatException('foto sin id local del reporte');
    }
    if (!PhotoPaths.isSafeRelativePath(relativePath)) {
      throw FormatException('ruta de foto no relativa: $relativePath');
    }
    if (bytes < 0) {
      throw FormatException('tamaño de foto negativo: $bytes');
    }
    if (mimeType.isEmpty) {
      throw const FormatException('foto sin tipo de archivo');
    }
  }

  /// Arma el payload de una foto recién capturada. El tipo sale de la
  /// extensión; si la extensión no es una de las conocidas queda
  /// `application/octet-stream` y el servidor la rechaza con
  /// `tipo_no_permitido` (inválido, visible): el teléfono no decide qué se
  /// acepta.
  /// Arma el payload de una foto que el piletero **eligió enviar sin ella**: no
  /// hay nada que subir. El trabajo avisa al servidor que la descarta
  /// (`accion: "descartar"`), así la web muestra «1 foto no se pudo enviar».
  factory PhotoJobPayload.discarded({
    required String photoId,
    required String reportLocalId,
    required String relativePath,
  }) => PhotoJobPayload(
    photoId: photoId,
    reportLocalId: reportLocalId,
    relativePath: relativePath,
    bytes: 0,
    mimeType: mimeTypeForPath(relativePath),
    discard: true,
  );

  factory PhotoJobPayload.forCapturedFile({
    required String photoId,
    required String reportLocalId,
    required String relativePath,
    required int bytes,
  }) => PhotoJobPayload(
    photoId: photoId,
    reportLocalId: reportLocalId,
    relativePath: relativePath,
    bytes: bytes,
    mimeType: mimeTypeForPath(relativePath),
  );

  /// Lee el payload de un trabajo. Lanza [FormatException] si falta algo o
  /// si la ruta no es relativa.
  factory PhotoJobPayload.fromJson(Map<String, Object?> json) {
    String text(String key) {
      final value = json[key];
      if (value is String) return value;
      throw FormatException('falta «$key» en el trabajo de foto');
    }

    final bytes = json[bytesKey];
    if (bytes is! int) {
      throw const FormatException('falta «bytes» en el trabajo de foto');
    }
    return PhotoJobPayload(
      photoId: text(photoIdKey),
      reportLocalId: text(reportLocalIdKey),
      relativePath: text(pathKey),
      bytes: bytes,
      mimeType: text(mimeTypeKey),
      discard: json[discardKey] == true,
    );
  }

  static const String photoIdKey = 'fotoId';
  static const String reportLocalIdKey = 'reporteLocalId';
  static const String pathKey = 'ruta';
  static const String bytesKey = 'bytes';
  static const String mimeTypeKey = 'tipo';
  static const String discardKey = 'descartar';

  /// UUID de la foto (el `foto_id` de `sign-upload`). Lo genera el teléfono al
  /// capturar y es la clave de idempotencia del servidor.
  final String photoId;

  /// La misma clave que el reporte manda como `client_local_id`: con ella el
  /// servidor vincula la foto a su reporte, llegue primero quien llegue.
  final String reportLocalId;

  /// Ruta del archivo relativa a la carpeta de documentos, con `/`.
  final String relativePath;

  /// Tamaño del archivo al capturar.
  final int bytes;

  /// Tipo MIME (`image/jpeg`, …).
  final String mimeType;

  /// El piletero eligió enviar el reporte sin esta foto: el trabajo solo la
  /// descarta en el servidor, no sube nada.
  final bool discard;

  Map<String, Object?> toJson() => {
    photoIdKey: photoId,
    reportLocalIdKey: reportLocalId,
    pathKey: relativePath,
    bytesKey: bytes,
    mimeTypeKey: mimeType,
    if (discard) discardKey: true,
  };

  /// Extensiones que el servidor acepta (`image/jpeg`, `png`, `webp`, `heic` y
  /// `heif`).
  static String mimeTypeForPath(String path) =>
      switch (p.extension(path).toLowerCase()) {
        '.jpg' || '.jpeg' => 'image/jpeg',
        '.png' => 'image/png',
        '.webp' => 'image/webp',
        '.heic' => 'image/heic',
        '.heif' => 'image/heif',
        _ => 'application/octet-stream',
      };
}

/// Pasa de la ruta absoluta que entrega la captura a la relativa que se guarda
/// en el trabajo, y de vuelta, contra la carpeta de documentos **de este
/// momento** (no la de cuando se sacó la foto).
final class PhotoPaths {
  PhotoPaths({required Future<String> Function() documentsDirectory})
    : _documentsDirectory = documentsDirectory;

  final Future<String> Function() _documentsDirectory;

  /// La ruta relativa de [absolutePath], con `/`. Lanza [ArgumentError] si el
  /// archivo no está dentro de la carpeta de documentos: una foto que no se
  /// puede nombrar de forma relativa no se puede encolar con garantías.
  Future<String> toRelative(String absolutePath) async {
    final root = await _documentsDirectory();
    if (!p.isWithin(root, absolutePath)) {
      throw ArgumentError.value(
        absolutePath,
        'absolutePath',
        'la foto no está dentro de la carpeta de documentos',
      );
    }
    return p.posix.joinAll(p.split(p.relative(absolutePath, from: root)));
  }

  /// La ruta absoluta de [relativePath] hoy. Lanza [FormatException] si no es
  /// una ruta relativa segura (sin `..` ni raíz).
  Future<String> resolve(String relativePath) async {
    if (!isSafeRelativePath(relativePath)) {
      throw FormatException('ruta de foto no relativa: $relativePath');
    }
    final root = await _documentsDirectory();
    return p.joinAll([root, ...relativePath.split('/')]);
  }

  /// Una ruta relativa «segura»: no vacía, sin raíz, sin `..`, sin
  /// separadores de Windows ni segmentos vacíos.
  static bool isSafeRelativePath(String path) {
    if (path.isEmpty || path.startsWith('/') || path.contains(r'\')) {
      return false;
    }
    final parts = path.split('/');
    return parts.every((part) => part.isNotEmpty && part != '.' && part != '..');
  }
}
