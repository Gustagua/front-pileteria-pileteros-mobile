import 'package:equatable/equatable.dart';

/// Estado del reporte.
enum ReportStatus {
  draft,
  pending,
  uploading,
  submitted,
  verified,
  rejected,
}

/// Item de propiedad medida en un reporte.
class ReportPropiedadItem extends Equatable {
  final String propiedadId;
  final String propiedadNombre;
  final double? valor;
  final String? unidad;
  final String? observacion;
  final bool enRango;

  const ReportPropiedadItem({
    required this.propiedadId,
    required this.propiedadNombre,
    this.valor,
    this.unidad,
    this.observacion,
    this.enRango = true,
  });

  @override
  List<Object?> get props => [
    propiedadId,
    propiedadNombre,
    valor,
    unidad,
    observacion,
    enRango,
  ];
}

/// Item de tarea realizada en un reporte.
class ReportTareaItem extends Equatable {
  final String tareaId;
  final String tareaNombre;
  final bool completada;
  final double? valor;
  final String? observacion;

  const ReportTareaItem({
    required this.tareaId,
    required this.tareaNombre,
    required this.completada,
    this.valor,
    this.observacion,
  });

  @override
  List<Object?> get props => [
    tareaId,
    tareaNombre,
    completada,
    valor,
    observacion,
  ];
}

/// Item de producto aplicado en un reporte.
class ReportProductoItem extends Equatable {
  final String productoId;
  final String productoNombre;
  final double cantidad;
  final String? unidad;
  final String? observacion;

  const ReportProductoItem({
    required this.productoId,
    required this.productoNombre,
    required this.cantidad,
    this.unidad,
    this.observacion,
  });

  @override
  List<Object?> get props => [
    productoId,
    productoNombre,
    cantidad,
    unidad,
    observacion,
  ];
}

/// Entidad de reporte del dominio.
class Report extends Equatable {
  final String id;
  final String? remoteId;
  final String piscinaId;
  final String piscinaNombre;
  final String cuentaId;
  final String cuentaNombre;
  final DateTime fechaVisita;
  final String? pileteroId;
  final String? pileteroNombre;
  final List<ReportPropiedadItem> propiedades;
  final List<ReportTareaItem> tareas;
  final List<ReportProductoItem> productos;
  final String? observacionGeneral;
  final List<String> fotos;
  final ReportStatus status;
  final DateTime createdAt;
  final DateTime? submittedAt;

  const Report({
    required this.id,
    this.remoteId,
    required this.piscinaId,
    required this.piscinaNombre,
    required this.cuentaId,
    required this.cuentaNombre,
    required this.fechaVisita,
    this.pileteroId,
    this.pileteroNombre,
    this.propiedades = const [],
    this.tareas = const [],
    this.productos = const [],
    this.observacionGeneral,
    this.fotos = const [],
    this.status = ReportStatus.draft,
    required this.createdAt,
    this.submittedAt,
  });

  /// Verifica si el reporte es local (no sincronizado).
  bool get isLocal => remoteId == null;

  /// Verifica si el reporte está pendiente de envío.
  bool get isPending => status == ReportStatus.pending || status == ReportStatus.uploading;

  /// Verifica si el reporte tiene contenido válido.
  bool get hasContent {
    return propiedades.any((p) => p.valor != null) ||
        tareas.any((t) => t.completada) ||
        productos.isNotEmpty;
  }

  @override
  List<Object?> get props => [
    id,
    remoteId,
    piscinaId,
    cuentaId,
    fechaVisita,
    status,
    createdAt,
  ];
}
