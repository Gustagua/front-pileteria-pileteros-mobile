import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'tarea_piscina_model.g.dart';

/// Modelo Hive para relación tarea-piscina con configuración de scheduling.
///
/// Unifica los campos de la anterior `task_config` en esta relación.
/// Incluye frecuencia, días de semana, y tracking de última ejecución.
@HiveType(typeId: 20)
class TareaPiscinaModel extends HiveObject
    with HiveEntityModel<TareaPiscina>, SyncableModel {
  @HiveField(0)
  final int tareaId;

  @HiveField(1)
  final int piscinaId;

  @HiveField(2)
  final bool obligatorio;

  @HiveField(3)
  @override
  final DateTime updatedAt;

  @HiveField(4)
  final int schemaVersion;

  // Campos de scheduling (migrados desde task_config)
  @HiveField(5)
  final String? tipoFrecuencia; // diaria, semanal, bisemanal, mensual, cada_x_dias, cada_x_semanas, cada_x_meses

  @HiveField(6)
  final List<int>? diasSemana; // 0=domingo, 1=lunes, ..., 6=sábado

  @HiveField(7)
  final int intervalo; // cada N días/semanas/meses

  @HiveField(8)
  final int? prioridad; // para ordenar

  @HiveField(9)
  final DateTime? ultimaEjecucion; // auto-actualizado por trigger

  @HiveField(10)
  final bool activo;

  /// Día del mes para frecuencias mensual/cada_x_meses (1-31).
  @HiveField(11)
  final int? diaDelMes;

  TareaPiscinaModel({
    required this.tareaId,
    required this.piscinaId,
    this.obligatorio = false,
    required this.updatedAt,
    this.schemaVersion = 3,
    this.tipoFrecuencia,
    this.diasSemana,
    this.intervalo = 1,
    this.prioridad,
    this.ultimaEjecucion,
    this.activo = true,
    this.diaDelMes,
  });

  /// Convierte desde entidad de dominio.
  factory TareaPiscinaModel.fromEntity(TareaPiscina entity) {
    return TareaPiscinaModel(
      tareaId: entity.tareaId,
      piscinaId: entity.piscinaId,
      obligatorio: entity.obligatorio,
      updatedAt: DateTime.now(),
      tipoFrecuencia: entity.tipoFrecuencia?.value,
      diasSemana: entity.diasSemana,
      intervalo: entity.intervalo,
      diaDelMes: entity.diaDelMes,
      prioridad: entity.prioridad,
      ultimaEjecucion: entity.ultimaEjecucion,
      activo: entity.activo,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  TareaPiscina toEntity() {
    return TareaPiscina(
      tareaId: tareaId,
      piscinaId: piscinaId,
      obligatorio: obligatorio,
      tipoFrecuencia: tipoFrecuencia != null 
          ? TipoFrecuencia.fromString(tipoFrecuencia!) 
          : null,
      diasSemana: diasSemana,
      intervalo: intervalo,
      diaDelMes: diaDelMes,
      prioridad: prioridad,
      ultimaEjecucion: ultimaEjecucion,
      activo: activo,
    );
  }
}
