import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'tarea_model.g.dart';

/// Modelo Hive para tareas (catálogo global de tareas disponibles).
@HiveType(typeId: 2)
class TareaModel extends HiveObject
    with HiveEntityModel<Tarea>, SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final String nombre;

  @HiveField(2)
  final String? descripcion;

  @HiveField(3)
  final String? instrucciones;

  @HiveField(4)
  final int orden;

  @HiveField(5)
  final bool requiereFoto;

  @HiveField(6)
  final bool activo;

  @HiveField(7)
  @override
  final DateTime updatedAt;

  @HiveField(8)
  final DateTime createdAt;

  TareaModel({
    required this.id,
    required this.nombre,
    this.descripcion,
    this.instrucciones,
    this.orden = 0,
    this.requiereFoto = false,
    this.activo = true,
    required this.updatedAt,
    required this.createdAt,
  });

  /// Convierte desde entidad de dominio.
  factory TareaModel.fromEntity(Tarea tarea) {
    return TareaModel(
      id: tarea.id,
      nombre: tarea.nombre,
      descripcion: tarea.descripcion,
      instrucciones: tarea.instrucciones,
      orden: tarea.orden,
      requiereFoto: tarea.requiereFoto,
      activo: tarea.activo,
      updatedAt: tarea.updatedAt,
      createdAt: tarea.createdAt,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  Tarea toEntity() {
    return Tarea(
      id: id,
      nombre: nombre,
      descripcion: descripcion,
      instrucciones: instrucciones,
      orden: orden,
      requiereFoto: requiereFoto,
      activo: activo,
      updatedAt: updatedAt,
      createdAt: createdAt,
    );
  }
}
