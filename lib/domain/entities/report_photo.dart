import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;

/// Ciclo de archivo de una foto del servidor (`reporte_imagenes.estado_archivo`).
///
/// Es el ciclo de retención del histórico, no el estado del envío
/// (`estado_foto`). Un valor desconocido se trata como [activa]: ante la duda
/// se intenta mostrar la foto.
enum PhotoArchiveState {
  activa,
  recomprimida,
  archivada;

  /// Valor de la columna `estado_archivo`; `null` o desconocido = [activa].
  static PhotoArchiveState fromColumn(Object? value) {
    for (final state in PhotoArchiveState.values) {
      if (state.name == value) return state;
    }
    return PhotoArchiveState.activa;
  }
}

/// [ReporteImagen] con el ciclo de archivo.
///
/// `gustagua_core` v0.0.1 todavía no trae `estado_archivo`: el campo vive acá
/// hasta que la lib lo incorpore (subir tag y `ref`). Las fotos que vienen de
/// otra fuente (borradores y cola local) son [ReporteImagen] simples y cuentan
/// como activas.
class ArchivableReportPhoto extends ReporteImagen {
  ArchivableReportPhoto({
    super.id,
    super.reporteId,
    required super.url,
    super.createdAt,
    this.archiveState = PhotoArchiveState.activa,
  });

  factory ArchivableReportPhoto.fromJson(Map<String, dynamic> json) {
    final base = ReporteImagen.fromJson(json);
    return ArchivableReportPhoto(
      id: base.id,
      reporteId: base.reporteId,
      url: base.url,
      createdAt: base.createdAt,
      archiveState: PhotoArchiveState.fromColumn(json['estado_archivo']),
    );
  }

  final PhotoArchiveState archiveState;
}

/// `true` si la foto está archivada: el servidor ya no la sirve y no hay que
/// pedirla.
bool isReportPhotoArchived(ReporteImagen photo) =>
    photo is ArchivableReportPhoto &&
    photo.archiveState == PhotoArchiveState.archivada;
