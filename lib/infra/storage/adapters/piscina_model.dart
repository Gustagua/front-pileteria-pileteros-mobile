import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'piscina_model.g.dart';

/// Modelo Hive para piscinas.
@HiveType(typeId: 1)
class PiscinaModel extends HiveObject
    with HiveEntityModel<Piscina>, SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final String cuentaId;

  @HiveField(2)
  final String nombre;

  @HiveField(3)
  final String? ubicacion;

  @HiveField(4)
  final int? litros;

  @HiveField(5)
  final int? superficieM2;

  @HiveField(6)
  final String? descripcion;

  @HiveField(7)
  final bool activo;

  @HiveField(8)
  @override
  final DateTime updatedAt;

  @HiveField(9)
  final DateTime createdAt;

  PiscinaModel({
    required this.id,
    required this.cuentaId,
    required this.nombre,
    this.ubicacion,
    this.litros,
    this.superficieM2,
    this.descripcion,
    this.activo = true,
    required this.updatedAt,
    required this.createdAt,
  });

  /// Convierte desde entidad de dominio.
  factory PiscinaModel.fromEntity(Piscina piscina) {
    return PiscinaModel(
      id: piscina.id,
      cuentaId: piscina.cuentaId,
      nombre: piscina.nombre,
      ubicacion: piscina.ubicacion,
      litros: piscina.litros,
      superficieM2: piscina.superficieM2,
      descripcion: piscina.descripcion,
      activo: piscina.activo,
      updatedAt: piscina.updatedAt,
      createdAt: piscina.createdAt,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  Piscina toEntity() {
    return Piscina(
      id: id,
      cuentaId: cuentaId,
      nombre: nombre,
      ubicacion: ubicacion,
      litros: litros,
      superficieM2: superficieM2,
      descripcion: descripcion,
      activo: activo,
      updatedAt: updatedAt,
      createdAt: createdAt,
    );
  }
}
