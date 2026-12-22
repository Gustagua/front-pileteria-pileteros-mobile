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

/// Estado del envío de una foto (`reporte_imagenes.estado_foto`).
enum PhotoUploadState {
  /// Declarada por el reporte, todavía no llegó al servidor (sin URL).
  pendiente,

  /// Ya está en el servidor.
  vinculada,

  /// El piletero la descartó con constancia: no llega nunca.
  descartada;

  /// `null` o desconocido (servidor viejo) = [vinculada].
  static PhotoUploadState fromColumn(Object? value) {
    for (final state in PhotoUploadState.values) {
      if (state.name == value) return state;
    }
    return PhotoUploadState.vinculada;
  }
}

/// [ReporteImagen] con el ciclo de archivo y el estado del envío.
///
/// `gustagua_core` v0.0.1 todavía no trae `estado_archivo`, `estado_foto` ni
/// `foto_id`: viven acá hasta que la lib los incorpore (subir tag y `ref`). Las
/// fotos que vienen de otra fuente (borradores y cola local) son
/// [ReporteImagen] simples y cuentan como activas.
class ArchivableReportPhoto extends ReporteImagen {
  ArchivableReportPhoto({
    super.id,
    super.reporteId,
    required super.url,
    super.createdAt,
    this.archiveState = PhotoArchiveState.activa,
    this.uploadState = PhotoUploadState.vinculada,
    this.fotoId,
  });

  /// No usa `ReporteImagen.fromJson`: exige `url`, y una foto pendiente o
  /// descartada no tiene.
  factory ArchivableReportPhoto.fromJson(Map<String, dynamic> json) {
    final createdAt = json['created_at'] as String?;
    return ArchivableReportPhoto(
      id: json['id'] as int?,
      reporteId: json['reporte_id'] as int?,
      url: json['url'] as String? ?? '',
      createdAt: createdAt == null ? null : DateTime.parse(createdAt),
      archiveState: PhotoArchiveState.fromColumn(json['estado_archivo']),
      uploadState: PhotoUploadState.fromColumn(json['estado_foto']),
      fotoId: json['foto_id'] as String?,
    );
  }

  final PhotoArchiveState archiveState;
  final PhotoUploadState uploadState;

  /// Id que el teléfono le puso a la foto al sacarla.
  final String? fotoId;
}

/// `true` si la foto está archivada: el servidor ya no la sirve y no hay que
/// pedirla.
bool isReportPhotoArchived(ReporteImagen photo) =>
    photo is ArchivableReportPhoto &&
    photo.archiveState == PhotoArchiveState.archivada;

/// Estado del envío de [photo] (una foto local cuenta como vinculada).
PhotoUploadState reportPhotoUploadState(ReporteImagen photo) =>
    photo is ArchivableReportPhoto
    ? photo.uploadState
    : PhotoUploadState.vinculada;
