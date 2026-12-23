// lib/infra/sync/adapters/photo_job_payload.dart
//
// Lo que un trabajo de foto lleva en su `payload` (SYNC-23, mobile#67) y cómo
// se guarda la ruta del archivo: RELATIVA a la carpeta de documentos de la app
// y no absoluta (D-27). En iOS la ruta del contenedor puede cambiar entre
// versiones de la app; con una ruta absoluta el archivo «desaparecía» y la foto
// se daba por perdida.

import 'package:path/path.dart' as p;

/// Una foto que este trabajo reemplaza («Sacar de nuevo», mobile#147).
final class ReplacedPhoto {
  const ReplacedPhoto({required this.photoId, this.relativePath});

  /// El `foto_id` que el servidor deja de esperar.
  final String photoId;

  /// Su archivo en el teléfono, relativo como [PhotoJobPayload.relativePath].
  /// `null` si no se sabe (el trabajo viejo tenía los datos dañados).
  final String? relativePath;
}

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
    this.capturedAt,
    this.replaces = const [],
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
    for (final replaced in replaces) {
      final path = replaced.relativePath;
      if (replaced.photoId.isEmpty ||
          (path != null && !PhotoPaths.isSafeRelativePath(path))) {
        throw const FormatException('foto reemplazada con datos dañados');
      }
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
    DateTime? capturedAt,
    List<ReplacedPhoto> replaces = const [],
  }) => PhotoJobPayload(
    photoId: photoId,
    reportLocalId: reportLocalId,
    relativePath: relativePath,
    bytes: bytes,
    mimeType: mimeTypeForPath(relativePath),
    capturedAt: capturedAt,
    replaces: replaces,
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
      // Opcional y tolerante: un trabajo viejo no lo trae y una hora ilegible
      // no debe impedir subir la foto.
      capturedAt: _tryParseDate(json[capturedAtKey]),
      replaces: _parseReplaced(json[replacesKey]),
    );
  }

  static List<ReplacedPhoto> _parseReplaced(Object? value) {
    if (value == null) return const [];
    if (value is! List) {
      throw const FormatException('«$replacesKey» no es una lista');
    }
    return [
      for (final entry in value)
        if (entry is Map &&
            entry[photoIdKey] is String &&
            (entry[pathKey] == null || entry[pathKey] is String))
          ReplacedPhoto(
            photoId: entry[photoIdKey] as String,
            relativePath: entry[pathKey] as String?,
          )
        else
          throw const FormatException('foto reemplazada con datos dañados'),
    ];
  }

  static DateTime? _tryParseDate(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toUtc() : null;

  static const String photoIdKey = 'fotoId';
  static const String reportLocalIdKey = 'reporteLocalId';
  static const String pathKey = 'ruta';
  static const String bytesKey = 'bytes';
  static const String mimeTypeKey = 'tipo';
  static const String discardKey = 'descartar';
  static const String capturedAtKey = 'capturadaEn';
  static const String replacesKey = 'reemplaza';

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

  /// Cuándo se sacó la foto (UTC), si se sabe. Solo sirve para medir cuánto
  /// tarda en llegar al servidor desde la captura (SYNC-34): no cambia nada de
  /// lo que se envía.
  final DateTime? capturedAt;

  /// Las fotos cuyo lugar toma esta, de la más vieja a la más nueva. Con más de
  /// una, la foto se sacó de nuevo varias veces antes de llegar al servidor.
  final List<ReplacedPhoto> replaces;

  Map<String, Object?> toJson() => {
    photoIdKey: photoId,
    reportLocalIdKey: reportLocalId,
    pathKey: relativePath,
    bytesKey: bytes,
    mimeTypeKey: mimeType,
    if (discard) discardKey: true,
    if (capturedAt != null) capturedAtKey: capturedAt!.toUtc().toIso8601String(),
    if (replaces.isNotEmpty)
      replacesKey: [
        for (final replaced in replaces)
          {
            photoIdKey: replaced.photoId,
            if (replaced.relativePath != null) pathKey: replaced.relativePath,
          },
      ],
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

/// Cuándo se sacó la foto de [path], según el nombre que le puso
/// `PhotoCaptureService` al guardarla (`<borrador>_<microsegundos>_<n>.<ext>`),
/// o `null` si el nombre no tiene esa forma o la hora no es creíble (anterior a
/// 2020 o de más de un día en el futuro respecto de [now]).
///
/// El borrador solo guarda la ruta de cada foto, no la hora: el nombre es lo
/// único que la conserva sin tocar el borrador (SYNC-34).
DateTime? photoCapturedAtFromPath(String path, {DateTime? now}) {
  final name = p.posix.basename(path.replaceAll(r'\', '/'));
  final match = RegExp(r'^.+_(\d{15,17})_\d+\.[A-Za-z0-9]+$').firstMatch(name);
  if (match == null) return null;
  final micros = int.tryParse(match.group(1)!);
  if (micros == null) return null;
  final at = DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
  final limit = (now ?? DateTime.now()).toUtc().add(const Duration(days: 1));
  if (at.year < 2020 || at.isAfter(limit)) return null;
  return at;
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
