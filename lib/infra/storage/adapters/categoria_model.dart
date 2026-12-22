import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'categoria_model.g.dart';

/// Modelo Hive para categorías de productos.
@HiveType(typeId: 6)
class CategoriaModel extends HiveObject
    with HiveEntityModel<Categoria>, SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final String nombre;

  @HiveField(2)
  final String? descripcion;

  @HiveField(3)
  final int? categoriaPadreId;

  @HiveField(4)
  final int orden;

  @HiveField(5)
  final bool activo;

  @HiveField(6)
  @override
  final DateTime updatedAt;

  @HiveField(7)
  final int schemaVersion;

  CategoriaModel({
    required this.id,
    required this.nombre,
    this.descripcion,
    this.categoriaPadreId,
    this.orden = 0,
    this.activo = true,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Convierte desde entidad de dominio.
  factory CategoriaModel.fromEntity(Categoria categoria) {
    return CategoriaModel(
      id: categoria.id,
      nombre: categoria.nombre,
      descripcion: categoria.descripcion,
      categoriaPadreId: categoria.categoriaPadreId,
      orden: categoria.orden,
      activo: categoria.activo,
      updatedAt: categoria.updatedAt,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  Categoria toEntity() {
    return Categoria(
      id: id,
      nombre: nombre,
      descripcion: descripcion,
      categoriaPadreId: categoriaPadreId,
      orden: orden,
      activo: activo,
      createdAt: updatedAt,
      updatedAt: updatedAt,
    );
  }
}
