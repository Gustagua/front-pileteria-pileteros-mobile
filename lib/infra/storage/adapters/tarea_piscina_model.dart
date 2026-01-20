import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive/hive.dart';

import 'hive_model_contract.dart';

part 'tarea_piscina_model.g.dart';

/// Modelo Hive para relación tarea-piscina.
///
/// Refleja exactamente la entidad TareaPiscina del core:
/// solo tareaId, piscinaId, obligatorio.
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

  TareaPiscinaModel({
    required this.tareaId,
    required this.piscinaId,
    this.obligatorio = false,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Convierte desde entidad de dominio.
  factory TareaPiscinaModel.fromEntity(TareaPiscina entity) {
    return TareaPiscinaModel(
      tareaId: entity.tareaId,
      piscinaId: entity.piscinaId,
      obligatorio: entity.obligatorio,
      updatedAt: DateTime.now(),
    );
  }

  /// Convierte a entidad de dominio.
  @override
  TareaPiscina toEntity() {
    return TareaPiscina(
      tareaId: tareaId,
      piscinaId: piscinaId,
      obligatorio: obligatorio,
    );
  }
}
