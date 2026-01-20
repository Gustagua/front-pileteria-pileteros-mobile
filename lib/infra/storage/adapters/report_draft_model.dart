import 'package:hive/hive.dart';

import 'hive_model_contract.dart';

part 'report_draft_model.g.dart';

/// Estado del borrador de reporte.
@HiveType(typeId: 19)
enum DraftStatus {
  @HiveField(0)
  empty,

  @HiveField(1)
  inProgress,

  @HiveField(2)
  complete,

  @HiveField(3)
  submitted,
}

/// Item de propiedad en un borrador.
@HiveType(typeId: 11)
class DraftPropiedadItem {
  @HiveField(0)
  final String propiedadId;

  @HiveField(1)
  final double? valor;

  @HiveField(2)
  final String? observacion;

  @HiveField(3)
  final DateTime? medidoAt;

  DraftPropiedadItem({
    required this.propiedadId,
    this.valor,
    this.observacion,
    this.medidoAt,
  });
}

/// Item de tarea en un borrador.
@HiveType(typeId: 12)
class DraftTareaItem {
  @HiveField(0)
  final String tareaId;

  @HiveField(1)
  final bool completada;

  @HiveField(2)
  final double? valor;

  @HiveField(3)
  final String? observacion;

  @HiveField(4)
  final DateTime? realizadaAt;

  DraftTareaItem({
    required this.tareaId,
    this.completada = false,
    this.valor,
    this.observacion,
    this.realizadaAt,
  });
}

/// Item de producto aplicado en un borrador.
@HiveType(typeId: 13)
class DraftProductoItem {
  @HiveField(0)
  final String productoId;

  @HiveField(1)
  final double cantidad;

  @HiveField(2)
  final String? unidadMedidaId;

  @HiveField(3)
  final String? observacion;

  DraftProductoItem({
    required this.productoId,
    required this.cantidad,
    this.unidadMedidaId,
    this.observacion,
  });
}

/// Modelo Hive para borradores de reportes.
/// Almacenados encriptados en drafts_box.
@HiveType(typeId: 10)
class ReportDraftModel extends HiveObject with LocalOnlyModel, SyncableModel {
  @HiveField(0)
  final String localId;

  @HiveField(1)
  final String piscinaId;

  @HiveField(2)
  final String cuentaId;

  @HiveField(3)
  final DateTime fechaVisita;

  @HiveField(4)
  final List<DraftPropiedadItem> propiedades;

  @HiveField(5)
  final List<DraftTareaItem> tareas;

  @HiveField(6)
  final List<DraftProductoItem> productos;

  @HiveField(7)
  final String? observacionGeneral;

  @HiveField(8)
  final List<String> fotosPaths;

  @HiveField(9)
  final DraftStatus status;

  @HiveField(10)
  final DateTime createdAt;

  @HiveField(11)
  @override
  final DateTime updatedAt;

  @HiveField(12)
  @override
  final int schemaVersion;

  ReportDraftModel({
    required this.localId,
    required this.piscinaId,
    required this.cuentaId,
    required this.fechaVisita,
    this.propiedades = const [],
    this.tareas = const [],
    this.productos = const [],
    this.observacionGeneral,
    this.fotosPaths = const [],
    this.status = DraftStatus.empty,
    required this.createdAt,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Crea una copia con campos actualizados.
  ReportDraftModel copyWith({
    String? localId,
    String? piscinaId,
    String? cuentaId,
    DateTime? fechaVisita,
    List<DraftPropiedadItem>? propiedades,
    List<DraftTareaItem>? tareas,
    List<DraftProductoItem>? productos,
    String? observacionGeneral,
    List<String>? fotosPaths,
    DraftStatus? status,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? schemaVersion,
  }) {
    return ReportDraftModel(
      localId: localId ?? this.localId,
      piscinaId: piscinaId ?? this.piscinaId,
      cuentaId: cuentaId ?? this.cuentaId,
      fechaVisita: fechaVisita ?? this.fechaVisita,
      propiedades: propiedades ?? this.propiedades,
      tareas: tareas ?? this.tareas,
      productos: productos ?? this.productos,
      observacionGeneral: observacionGeneral ?? this.observacionGeneral,
      fotosPaths: fotosPaths ?? this.fotosPaths,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
      schemaVersion: schemaVersion ?? this.schemaVersion,
    );
  }

  /// Verifica si el borrador tiene contenido significativo.
  bool get hasContent {
    return propiedades.isNotEmpty ||
        tareas.any((t) => t.completada) ||
        productos.isNotEmpty ||
        observacionGeneral != null ||
        fotosPaths.isNotEmpty;
  }

  /// Verifica si el borrador está listo para enviar.
  bool get isReadyToSubmit {
    // Debe tener al menos una propiedad medida o tarea completada
    final hasPropiedades = propiedades.any((p) => p.valor != null);
    final hasTareas = tareas.any((t) => t.completada);
    return hasPropiedades || hasTareas;
  }
}
