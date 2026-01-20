import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive/hive.dart';

import 'hive_model_contract.dart';

part 'task_config_model.g.dart';

/// Modelo Hive para configuración de frecuencia de tareas.
///
/// Refleja exactamente la entidad TaskConfig del core.
@HiveType(typeId: 21)
class TaskConfigModel extends HiveObject
    with HiveEntityModel<TaskConfig>, SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final int tareaId;

  @HiveField(2)
  final int? piscinaId;

  @HiveField(3)
  final String tipoFrecuencia; // Almacenamos como String

  @HiveField(4)
  final List<int>? diasSemana;

  @HiveField(5)
  final int intervalo;

  @HiveField(6)
  final int? prioridad;

  @HiveField(7)
  final bool activo;

  @HiveField(8)
  final DateTime createdAt;

  @HiveField(9)
  @override
  final DateTime updatedAt;

  @HiveField(10)
  final int schemaVersion;

  TaskConfigModel({
    required this.id,
    required this.tareaId,
    this.piscinaId,
    required this.tipoFrecuencia,
    this.diasSemana,
    required this.intervalo,
    this.prioridad,
    this.activo = true,
    required this.createdAt,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Convierte desde entidad de dominio.
  factory TaskConfigModel.fromEntity(TaskConfig entity) {
    return TaskConfigModel(
      id: entity.id,
      tareaId: entity.tareaId,
      piscinaId: entity.piscinaId,
      tipoFrecuencia: entity.tipoFrecuencia.value,
      diasSemana: entity.diasSemana,
      intervalo: entity.intervalo,
      prioridad: entity.prioridad,
      activo: entity.activo,
      createdAt: entity.createdAt,
      updatedAt: entity.updatedAt,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  TaskConfig toEntity() {
    return TaskConfig(
      id: id,
      tareaId: tareaId,
      piscinaId: piscinaId,
      tipoFrecuencia: TipoFrecuencia.fromString(tipoFrecuencia),
      diasSemana: diasSemana,
      intervalo: intervalo,
      prioridad: prioridad,
      activo: activo,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }
}
