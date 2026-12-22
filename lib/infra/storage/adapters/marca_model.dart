import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'marca_model.g.dart';

/// Modelo Hive para marcas de productos.
@HiveType(typeId: 7)
class MarcaModel extends HiveObject
    with HiveEntityModel<Marca>, SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final String nombre;

  @HiveField(2)
  final String? descripcion;

  @HiveField(3)
  final String? logoUrl;

  @HiveField(4)
  final bool activo;

  @HiveField(5)
  @override
  final DateTime updatedAt;

  @HiveField(6)
  final int schemaVersion;

  MarcaModel({
    required this.id,
    required this.nombre,
    this.descripcion,
    this.logoUrl,
    this.activo = true,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Convierte desde entidad de dominio.
  factory MarcaModel.fromEntity(Marca marca) {
    return MarcaModel(
      id: marca.id,
      nombre: marca.nombre,
      descripcion: marca.descripcion,
      logoUrl: marca.logoUrl,
      activo: marca.activo,
      updatedAt: marca.updatedAt,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  Marca toEntity() {
    return Marca(
      id: id,
      nombre: nombre,
      descripcion: descripcion,
      logoUrl: logoUrl,
      activo: activo,
      createdAt: updatedAt, // Usamos updatedAt como fallback
      updatedAt: updatedAt,
    );
  }
}
