/// DTOs para operaciones de reportes.
///
/// Estos DTOs se usan para transferir datos entre la UI y los use cases,
/// permitiendo una API más limpia que los modelos del dominio.
library;

/// DTO para crear un nuevo reporte borrador.
class CreateReportDto {
  const CreateReportDto({
    required this.piscinaId,
    required this.pileteroId,
    required this.fechaVisita,
    this.observaciones,
  });

  final int piscinaId;
  final String pileteroId;
  final DateTime fechaVisita;
  final String? observaciones;
}

/// DTO para actualizar un reporte borrador.
class UpdateReportDto {
  const UpdateReportDto({
    required this.localId,
    this.reactivoPh,
    this.reactivoCloro,
    this.salPpm,
    this.temperatura,
    this.porcentajeProduccion,
    this.observaciones,
  });

  final String localId;
  final double? reactivoPh;
  final double? reactivoCloro;
  final int? salPpm;
  final double? temperatura;
  final int? porcentajeProduccion;
  final String? observaciones;
}

/// DTO para agregar un item de producto a un reporte.
class AddReportItemDto {
  const AddReportItemDto({
    required this.reporteLocalId,
    required this.itemId,
    required this.cantidadUsada,
    this.nombreSnapshot,
    this.marcaSnapshot,
  });

  final String reporteLocalId;
  final int itemId;
  final double cantidadUsada;
  final String? nombreSnapshot;
  final String? marcaSnapshot;
}

/// DTO para agregar una tarea completada a un reporte.
class AddReportTareaDto {
  const AddReportTareaDto({
    required this.reporteLocalId,
    required this.tareaId,
    this.observacion,
  });

  final String reporteLocalId;
  final int tareaId;
  final String? observacion;
}

/// DTO para agregar una imagen a un reporte.
class AddReportImageDto {
  const AddReportImageDto({
    required this.reporteLocalId,
    required this.localPath,
  });

  final String reporteLocalId;
  final String localPath;
}
