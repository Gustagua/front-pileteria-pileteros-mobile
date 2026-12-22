import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'propiedad_model.g.dart';

/// Modelo Hive para propiedades (catálogo global de propiedades de piscina).
@HiveType(typeId: 4)
class PropiedadModel extends HiveObject
    with HiveEntityModel<Propiedad>, SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final String codigo;

  @HiveField(2)
  final String nombre;

  @HiveField(3)
  final String? descripcion;

  @HiveField(4)
  final String? icono;

  @HiveField(5)
  final bool activo;

  @HiveField(6)
  @override
  final DateTime updatedAt;

  @HiveField(7)
  final DateTime createdAt;

  PropiedadModel({
    required this.id,
    required this.codigo,
    required this.nombre,
    this.descripcion,
    this.icono,
    this.activo = true,
    required this.updatedAt,
    required this.createdAt,
  });

  /// Convierte desde entidad de dominio.
  factory PropiedadModel.fromEntity(Propiedad propiedad) {
    return PropiedadModel(
      id: propiedad.id,
      codigo: propiedad.codigo,
      nombre: propiedad.nombre,
      descripcion: propiedad.descripcion,
      icono: propiedad.icono,
      activo: propiedad.activo,
      updatedAt: propiedad.updatedAt,
      createdAt: propiedad.createdAt,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  Propiedad toEntity() {
    return Propiedad(
      id: id,
      codigo: codigo,
      nombre: nombre,
      descripcion: descripcion,
      icono: icono,
      activo: activo,
      updatedAt: updatedAt,
      createdAt: createdAt,
    );
  }
}
