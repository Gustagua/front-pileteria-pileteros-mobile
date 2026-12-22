import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'producto_model.g.dart';

/// Modelo Hive para productos químicos.
/// Corresponde a la entidad `Item` del core (tabla stock.items).
@HiveType(typeId: 5)
class ProductoModel extends HiveObject
    with HiveEntityModel<Item>, SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final String nombre;

  @HiveField(2)
  final String? descripcion;

  @HiveField(3)
  final int? marcaId;

  @HiveField(4)
  final int categoriaId;

  @HiveField(5)
  final int? unidadMedidaId;

  @HiveField(6)
  final String? codigo;

  @HiveField(7)
  final double? concentracion;

  @HiveField(8)
  final String tipo;

  @HiveField(9)
  final bool activo;

  @HiveField(10)
  @override
  final DateTime updatedAt;

  @HiveField(11)
  final int schemaVersion;

  ProductoModel({
    required this.id,
    required this.nombre,
    this.descripcion,
    this.marcaId,
    required this.categoriaId,
    this.unidadMedidaId,
    this.codigo,
    this.concentracion,
    this.tipo = 'producto',
    this.activo = true,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Convierte desde entidad de dominio (Item).
  factory ProductoModel.fromEntity(Item item) {
    return ProductoModel(
      id: item.id,
      nombre: item.nombre,
      descripcion: item.descripcion,
      marcaId: item.marcaId,
      categoriaId: item.categoriaId,
      unidadMedidaId: item.unidadMedidaId,
      codigo: item.codigo,
      concentracion: item.concentracion,
      tipo: item.tipo,
      activo: item.activo,
      updatedAt: item.updatedAt,
    );
  }

  /// Convierte a entidad de dominio (Item).
  @override
  Item toEntity() {
    return Item(
      id: id,
      nombre: nombre,
      descripcion: descripcion,
      marcaId: marcaId,
      categoriaId: categoriaId,
      unidadMedidaId: unidadMedidaId,
      codigo: codigo,
      concentracion: concentracion,
      tipo: tipo,
      activo: activo,
      metadata: {},
      createdAt: updatedAt,
      updatedAt: updatedAt,
    );
  }
}
