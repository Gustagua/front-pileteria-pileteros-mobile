import 'package:hive_ce/hive.dart';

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
}

/// Item de medición en un borrador (mediciones flexibles v2).
///
/// Reemplaza el antiguo DraftPropiedadItem que usaba propiedadId.
/// Ahora las mediciones se identifican por medicionTipoId.
@HiveType(typeId: 14)
class DraftMedicionItem {
  /// ID del tipo de medición (pileteria.medicion_tipos.id)
  @HiveField(0)
  final int medicionTipoId;

  /// Valor numérico (para tipos 'numerico', 'decimal', 'integer')
  @HiveField(1)
  final double? valorNumerico;

  /// Valor enum (para tipo 'enum', ej: 'bueno', 'malo')
  @HiveField(2)
  final String? valorEnum;

  /// Observación opcional sobre la medición
  @HiveField(3)
  final String? observacion;

  /// Timestamp de cuando se registró la medición
  @HiveField(4)
  final DateTime? medidoAt;

  DraftMedicionItem({
    required this.medicionTipoId,
    this.valorNumerico,
    this.valorEnum,
    this.observacion,
    this.medidoAt,
  });

  /// Verifica si tiene valor (numérico o enum).
  bool get hasValue => valorNumerico != null || valorEnum != null;

  /// Obtiene el valor como String para serialización.
  String? get valorString {
    if (valorNumerico != null) return valorNumerico.toString();
    if (valorEnum != null) return valorEnum;
    return null;
  }

  /// Crea una copia con campos actualizados.
  DraftMedicionItem copyWith({
    int? medicionTipoId,
    double? valorNumerico,
    String? valorEnum,
    String? observacion,
    DateTime? medidoAt,
  }) {
    return DraftMedicionItem(
      medicionTipoId: medicionTipoId ?? this.medicionTipoId,
      valorNumerico: valorNumerico ?? this.valorNumerico,
      valorEnum: valorEnum ?? this.valorEnum,
      observacion: observacion ?? this.observacion,
      medidoAt: medidoAt ?? this.medidoAt,
    );
  }
}

/// Item de propiedad en un borrador.
/// @deprecated Usar DraftMedicionItem para mediciones flexibles.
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

  /// @deprecated Usar [mediciones] para mediciones flexibles.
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

  // ══════════════════════════════════════════════════════════
  // MEDICIONES FLEXIBLES (v2)
  // Reemplaza los campos hardcodeados de propiedades
  // ══════════════════════════════════════════════════════════

  /// Mediciones del reporte usando el nuevo sistema flexible.
  /// `Map<medicionTipoId, DraftMedicionItem>`
  @HiveField(13)
  final List<DraftMedicionItem> mediciones;

  /// Estado general de la piscina (0-4).
  /// 0=Muy malo, 1=Malo, 2=Regular, 3=Bueno, 4=Excelente
  @HiveField(14)
  final int? estadoPiscina;

  /// ID de marca seleccionada para productos.
  @HiveField(15)
  final int? marcaId;

  /// Usuario que creó el borrador (`auth.users.id`). Solo ese usuario lo ve,
  /// lo edita y lo envía (mobile#102). `null` en los borradores de antes de
  /// tener dueño: se asignan al primer usuario que inicia sesión.
  @HiveField(16)
  final String? ownerId;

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
    this.schemaVersion = 2,
    this.mediciones = const [],
    this.estadoPiscina,
    this.marcaId,
    this.ownerId,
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
    List<DraftMedicionItem>? mediciones,
    int? estadoPiscina,
    int? marcaId,
    String? ownerId,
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
      mediciones: mediciones ?? this.mediciones,
      estadoPiscina: estadoPiscina ?? this.estadoPiscina,
      marcaId: marcaId ?? this.marcaId,
      ownerId: ownerId ?? this.ownerId,
    );
  }

  /// Verifica si el borrador tiene contenido significativo.
  bool get hasContent {
    return mediciones.any((m) => m.hasValue) ||
        propiedades.isNotEmpty ||
        tareas.any((t) => t.completada) ||
        productos.isNotEmpty ||
        observacionGeneral != null ||
        fotosPaths.isNotEmpty;
  }

  /// Verifica si el borrador está listo para enviar.
  bool get isReadyToSubmit {
    // Debe tener al menos una medición registrada o tarea completada
    final hasMediciones = mediciones.any((m) => m.hasValue);
    final hasPropiedades = propiedades.any((p) => p.valor != null);
    final hasTareas = tareas.any((t) => t.completada);
    return hasMediciones || hasPropiedades || hasTareas;
  }

  // ══════════════════════════════════════════════════════════
  // HELPERS PARA MEDICIONES
  // ══════════════════════════════════════════════════════════

  /// Obtiene una medición por tipo ID.
  DraftMedicionItem? getMedicion(int medicionTipoId) {
    return mediciones.cast<DraftMedicionItem?>().firstWhere(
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

  /// Crea copia con una medición actualizada.
  ReportDraftModel setMedicion(DraftMedicionItem item) {
    final newMediciones = mediciones
        .where((m) => m.medicionTipoId != item.medicionTipoId)
        .toList()
      ..add(item);
    return copyWith(mediciones: newMediciones);
  }

  /// Crea copia con una medición numérica actualizada.
  ReportDraftModel setMedicionValor(int medicionTipoId, double? valor) {
    return setMedicion(DraftMedicionItem(
      medicionTipoId: medicionTipoId,
      valorNumerico: valor,
      medidoAt: DateTime.now(),
    ));
  }

  /// Crea copia con una medición enum actualizada.
  ReportDraftModel setMedicionEnum(int medicionTipoId, String? valor) {
    return setMedicion(DraftMedicionItem(
      medicionTipoId: medicionTipoId,
      valorEnum: valor,
      medidoAt: DateTime.now(),
    ));
  }
}
