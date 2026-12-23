// lib/infra/sync/photo_cleanup/photo_reference_source.dart
//
// Quién «nombra» un archivo de foto del teléfono (SYNC-23, mobile#68, T-25).
//
// El barrido de fotos (`PhotoFileSweeper`) no borra un archivo que todavía
// nombre un borrador o un trabajo del motor. Cada una de esas fuentes entrega
// los textos donde puede aparecer una ruta de foto; el barrido mira si la ruta
// del archivo está dentro de alguno.
//
// Se compara por **texto contenido** y no por ruta exacta a propósito: los
// borradores guardan rutas ABSOLUTAS (D-27), los trabajos nuevos guardan rutas
// relativas, y una ruta absoluta de otro contenedor de iOS sigue terminando en
// la misma ruta relativa. Contener es más amplio que igualar, y lo amplio solo
// puede dejar un archivo de más: ante la duda, no se borra.

import 'package:hive_ce/hive.dart';

import '../../storage/adapters/report_draft_model.dart';

/// Una fuente no se pudo leer (box cerrado, entrada de un tipo desconocido).
///
/// El barrido que la recibe **no borra nada**: sin saber qué se nombra, no se
/// sabe qué es seguro borrar.
final class PhotoReferenceUnavailable implements Exception {
  const PhotoReferenceUnavailable(this.message);

  final String message;

  @override
  String toString() => 'PhotoReferenceUnavailable: $message';
}

/// Algo del teléfono que puede nombrar archivos de fotos.
abstract interface class PhotoReferenceSource {
  /// Cómo se llama la fuente, para el log y el motivo de un barrido cortado.
  String get name;

  /// Los textos donde puede aparecer la ruta de una foto (rutas sueltas o
  /// JSON que las contiene).
  ///
  /// Lanza [PhotoReferenceUnavailable] si no puede leer **todo**: una lectura
  /// parcial no sirve, porque lo que faltó leer podría nombrar el archivo.
  Future<Iterable<String>> namedTexts();
}

/// Una fuente que lee todas las entradas de un box de Hive.
final class BoxPhotoReferences implements PhotoReferenceSource {
  BoxPhotoReferences({
    required this.name,
    required Box<dynamic>? Function() box,
    required Iterable<String> Function(Object value) textsOf,
  }) : _box = box,
       _textsOf = textsOf;

  /// Los borradores de reporte: `fotosPaths` de cada uno cuyo estado cumpla
  /// [where] (sin él, de todos).
  factory BoxPhotoReferences.drafts(
    Box<dynamic>? Function() box, {
    bool Function(DraftStatus status)? where,
  }) => BoxPhotoReferences(
    name: 'borradores',
    box: box,
    textsOf: (value) => switch (value) {
      ReportDraftModel(:final fotosPaths, :final status) =>
        where == null || where(status) ? fotosPaths : const <String>[],
      _ => throw PhotoReferenceUnavailable(
        'borradores: tipo de entrada desconocido (${value.runtimeType})',
      ),
    },
  );

  /// Los borradores de reportes que todavía no se enviaron.
  factory BoxPhotoReferences.unsentDrafts(Box<dynamic>? Function() box) =>
      BoxPhotoReferences.drafts(
        box,
        where: (status) => status != DraftStatus.complete,
      );

  /// Los borradores de reportes ya enviados (`complete`).
  factory BoxPhotoReferences.sentDrafts(Box<dynamic>? Function() box) =>
      BoxPhotoReferences.drafts(
        box,
        where: (status) => status == DraftStatus.complete,
      );

  @override
  final String name;

  final Box<dynamic>? Function() _box;
  final Iterable<String> Function(Object value) _textsOf;

  @override
  Future<Iterable<String>> namedTexts() async {
    final box = _box();
    if (box == null || !box.isOpen) {
      throw PhotoReferenceUnavailable('$name: el almacén no está abierto');
    }
    final texts = <String>[];
    try {
      for (final value in box.values) {
        if (value == null) continue;
        texts.addAll(_textsOf(value as Object));
      }
    } on PhotoReferenceUnavailable {
      rethrow;
    } on Object catch (e) {
      throw PhotoReferenceUnavailable('$name: no se pudo leer ($e)');
    }
    return texts;
  }
}
