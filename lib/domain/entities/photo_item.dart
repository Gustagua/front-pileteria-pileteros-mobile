import 'dart:io';

import 'package:equatable/equatable.dart';

/// Foto con metadatos para reportes.
///
/// Mantiene referencia al archivo local y un nombre único para upload.
class PhotoItem extends Equatable {
  /// Archivo local de la foto.
  final File file;

  /// Nombre único para identificación y upload.
  /// Formato: `{reportId}_{timestamp}.{ext}`
  final String uniqueName;

  /// Versión para invalidar caché de FileImage tras ediciones.
  final int version;

  /// Timestamp de captura.
  final DateTime capturedAt;

  const PhotoItem({
    required this.file,
    required this.uniqueName,
    this.version = 0,
    required this.capturedAt,
  });

  /// Crea una foto con nombre único generado.
  factory PhotoItem.create({
    required File file,
    String? reportId,
  }) {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final extension = file.path.split('.').last.toLowerCase();
    final prefix = reportId ?? 'draft';
    final uniqueName = '${prefix}_foto_$timestamp.$extension';

    return PhotoItem(
      file: file,
      uniqueName: uniqueName,
      version: 0,
      capturedAt: DateTime.now(),
    );
  }

  /// Crea desde un path existente (para cargar drafts).
  factory PhotoItem.fromPath(String path) {
    final file = File(path);
    final name = path.split(Platform.pathSeparator).last;
    return PhotoItem(
      file: file,
      uniqueName: name,
      version: 0,
      capturedAt: DateTime.now(),
    );
  }

  PhotoItem copyWith({
    File? file,
    String? uniqueName,
    int? version,
    DateTime? capturedAt,
  }) {
    return PhotoItem(
      file: file ?? this.file,
      uniqueName: uniqueName ?? this.uniqueName,
      version: version ?? this.version,
      capturedAt: capturedAt ?? this.capturedAt,
    );
  }

  /// Incrementa versión (útil tras editar/rotar).
  PhotoItem incrementVersion() => copyWith(version: version + 1);

  /// Path del archivo.
  String get path => file.path;

  /// Verifica si el archivo existe.
  Future<bool> exists() => file.exists();

  @override
  List<Object?> get props => [uniqueName, version];

  @override
  String toString() =>
      'PhotoItem(name: $uniqueName, v: $version, path: ${file.path})';
}
