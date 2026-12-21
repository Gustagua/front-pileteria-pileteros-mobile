// lib/domain/core/missing_photos_failure.dart
//
// Al enviar un reporte, una o más fotos del borrador ya no tienen su archivo en
// el teléfono (SYNC-26, mobile#42). El envío se frena y el piletero elige entre
// volver a sacarlas o enviar el reporte sin ellas (decisión del orquestador,
// 21/12/2026, por «Foto dañada» y «Rep. y fotos» de Cristian).

import 'result.dart';

/// Las fotos del borrador que ya no están en el teléfono.
///
/// No es un error de red ni del servidor: no se reintenta solo. La pantalla
/// pregunta qué hacer con [paths] (las rutas tal cual las guarda el borrador).
class MissingPhotosFailure extends Failure {
  const MissingPhotosFailure({required super.message, required this.paths})
    : super(code: 'fotos_faltantes');

  /// Rutas de las fotos sin archivo, como están en el borrador.
  final List<String> paths;
}
