import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'report_detail_cache_model.g.dart';

/// Modelo Hive para cache de detalles de reportes remotos.
/// Usado para mostrar reportes históricos sin conexión.
@HiveType(typeId: 40)
class ReportDetailCacheModel extends HiveObject with LocalOnlyModel {
  @HiveField(0)
  final String reporteId;

  @HiveField(1)
  final String piscinaId;

  @HiveField(2)
  final String piscinaNombre;

  @HiveField(3)
  final String cuentaId;

  @HiveField(4)
  final String cuentaNombre;

  @HiveField(5)
  final DateTime fechaVisita;

  @HiveField(6)
  final String? pileteroNombre;

  @HiveField(7)
  final String? observacionGeneral;

  @HiveField(8)
  final List<CachedPropiedadItem> propiedades;

  @HiveField(9)
  final List<CachedTareaItem> tareas;

  @HiveField(10)
  final List<CachedProductoItem> productos;

  @HiveField(11)
  final List<String> fotosUrls;

  @HiveField(12)
  final String? estado;

  @HiveField(13)
  final DateTime cachedAt;

  @HiveField(14)
  final DateTime? expiresAt;

  @HiveField(15)
  @override
  final int schemaVersion;

  ReportDetailCacheModel({
    required this.reporteId,
    required this.piscinaId,
    required this.piscinaNombre,
    required this.cuentaId,
    required this.cuentaNombre,
    required this.fechaVisita,
    this.pileteroNombre,
    this.observacionGeneral,
    this.propiedades = const [],
    this.tareas = const [],
    this.productos = const [],
    this.fotosUrls = const [],
    this.estado,
    required this.cachedAt,
    this.expiresAt,
    this.schemaVersion = 1,
  });

  /// Verifica si el cache está expirado (24 horas por defecto).
  bool get isExpired {
    final expiry = expiresAt ?? cachedAt.add(const Duration(hours: 24));
    return DateTime.now().isAfter(expiry);
  }
}

/// Item de propiedad cacheado.
@HiveType(typeId: 41)
class CachedPropiedadItem {
  @HiveField(0)
  final String nombre;

  @HiveField(1)
  final double? valor;

  @HiveField(2)
  final String? unidad;

  @HiveField(3)
  final String? observacion;

  @HiveField(4)
  final bool enRango;

  CachedPropiedadItem({
    required this.nombre,
    this.valor,
    this.unidad,
    this.observacion,
    this.enRango = true,
  });
}

/// Item de tarea cacheado.
@HiveType(typeId: 42)
class CachedTareaItem {
  @HiveField(0)
  final String nombre;

  @HiveField(1)
  final bool completada;

  @HiveField(2)
  final double? valor;

  @HiveField(3)
  final String? observacion;

  CachedTareaItem({
    required this.nombre,
    required this.completada,
    this.valor,
    this.observacion,
  });
}

/// Item de producto cacheado.
@HiveType(typeId: 43)
class CachedProductoItem {
  @HiveField(0)
  final String nombre;

  @HiveField(1)
  final double cantidad;

  @HiveField(2)
  final String? unidad;

  @HiveField(3)
  final String? observacion;

  CachedProductoItem({
    required this.nombre,
    required this.cantidad,
    this.unidad,
    this.observacion,
  });
}
