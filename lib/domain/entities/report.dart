import 'package:equatable/equatable.dart';
import 'package:gustagua_core/gustagua_core.dart';

import 'report_medicion_item.dart';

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
/// @deprecated Usar ReportMedicionItem para mediciones flexibles.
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
  
  // ══════════════════════════════════════════════════════════════════════════
  // MEDICIONES FLEXIBLES (v2)
  // ══════════════════════════════════════════════════════════════════════════
  
  /// Mediciones del reporte usando el sistema configurable.
  final List<ReportMedicionItem> mediciones;
  
  /// @deprecated Usar [mediciones] para mediciones flexibles.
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
    this.mediciones = const [],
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
    return mediciones.any((m) => m.hasValue) ||
        propiedades.any((p) => p.valor != null) ||
        tareas.any((t) => t.completada) ||
        productos.isNotEmpty;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // HELPERS PARA MEDICIONES
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene una medición por tipo ID.
  ReportMedicionItem? getMedicion(int medicionTipoId) {
    return mediciones.cast<ReportMedicionItem?>().firstWhere(
          (m) => m?.medicionTipoId == medicionTipoId,
          orElse: () => null,
        );
  }

  /// Obtiene el valor numérico de una medición.
  double? getMedicionValor(int medicionTipoId) {
    return getMedicion(medicionTipoId)?.valorNumerico;
  }

  /// Obtiene el valor enum de una medición.
  String? getMedicionEnum(int medicionTipoId) {
    return getMedicion(medicionTipoId)?.valorEnum;
  }

  /// Obtiene el estado de una medición.
  MedicionEstado getMedicionEstado(int medicionTipoId) {
    return getMedicion(medicionTipoId)?.estado ?? MedicionEstado.sinDato;
  }

  /// Crea una copia con mediciones actualizadas.
  Report copyWith({
    String? id,
    String? remoteId,
    String? piscinaId,
    String? piscinaNombre,
    String? cuentaId,
    String? cuentaNombre,
    DateTime? fechaVisita,
    String? pileteroId,
    String? pileteroNombre,
    List<ReportMedicionItem>? mediciones,
    List<ReportPropiedadItem>? propiedades,
    List<ReportTareaItem>? tareas,
    List<ReportProductoItem>? productos,
    String? observacionGeneral,
    List<String>? fotos,
    ReportStatus? status,
    DateTime? createdAt,
    DateTime? submittedAt,
  }) {
    return Report(
      id: id ?? this.id,
      remoteId: remoteId ?? this.remoteId,
      piscinaId: piscinaId ?? this.piscinaId,
      piscinaNombre: piscinaNombre ?? this.piscinaNombre,
      cuentaId: cuentaId ?? this.cuentaId,
      cuentaNombre: cuentaNombre ?? this.cuentaNombre,
      fechaVisita: fechaVisita ?? this.fechaVisita,
      pileteroId: pileteroId ?? this.pileteroId,
      pileteroNombre: pileteroNombre ?? this.pileteroNombre,
      mediciones: mediciones ?? this.mediciones,
      propiedades: propiedades ?? this.propiedades,
      tareas: tareas ?? this.tareas,
      productos: productos ?? this.productos,
      observacionGeneral: observacionGeneral ?? this.observacionGeneral,
      fotos: fotos ?? this.fotos,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      submittedAt: submittedAt ?? this.submittedAt,
    );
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
