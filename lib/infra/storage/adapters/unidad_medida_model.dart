import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'unidad_medida_model.g.dart';

/// Modelo Hive para unidades de medida.
@HiveType(typeId: 8)
class UnidadMedidaModel extends HiveObject
    with HiveEntityModel<UnidadMedida>, SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final String nombre;

  @HiveField(2)
  final String abreviatura;

  @HiveField(3)
  final String? tipo;

  @HiveField(4)
  final bool activo;

  @HiveField(5)
  @override
  final DateTime updatedAt;

  @HiveField(6)
  final int schemaVersion;

  UnidadMedidaModel({
    required this.id,
    required this.nombre,
    required this.abreviatura,
    this.tipo,
    this.activo = true,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Convierte desde entidad de dominio.
  factory UnidadMedidaModel.fromEntity(UnidadMedida unidad) {
    return UnidadMedidaModel(
      id: unidad.id,
      nombre: unidad.nombre,
      abreviatura: unidad.abreviatura,
      tipo: unidad.tipo,
      activo: unidad.activo,
      updatedAt: unidad.updatedAt,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  UnidadMedida toEntity() {
    return UnidadMedida(
      id: id,
      nombre: nombre,
      abreviatura: abreviatura,
      tipo: tipo,
      activo: activo,
      createdAt: updatedAt,
      updatedAt: updatedAt,
    );
  }
}
