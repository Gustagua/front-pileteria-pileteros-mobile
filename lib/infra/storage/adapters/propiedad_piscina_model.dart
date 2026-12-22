import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'propiedad_piscina_model.g.dart';

/// Modelo Hive para relación propiedad-piscina.
///
/// Refleja exactamente la entidad PropiedadPiscina del core:
/// solo propiedadId, piscinaId, metadata.
@HiveType(typeId: 22)
class PropiedadPiscinaModel extends HiveObject
    with HiveEntityModel<PropiedadPiscina>, SyncableModel {
  @HiveField(0)
  final int propiedadId;

  @HiveField(1)
  final int piscinaId;

  @HiveField(2)
  final Map<String, dynamic> metadata;

  @HiveField(3)
  @override
  final DateTime updatedAt;

  @HiveField(4)
  final int schemaVersion;

  PropiedadPiscinaModel({
    required this.propiedadId,
    required this.piscinaId,
    this.metadata = const {},
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Convierte desde entidad de dominio.
  factory PropiedadPiscinaModel.fromEntity(PropiedadPiscina entity) {
    return PropiedadPiscinaModel(
      propiedadId: entity.propiedadId,
      piscinaId: entity.piscinaId,
      metadata: entity.metadata,
      updatedAt: DateTime.now(),
    );
  }

  /// Convierte a entidad de dominio.
  @override
  PropiedadPiscina toEntity() {
    return PropiedadPiscina(
      propiedadId: propiedadId,
      piscinaId: piscinaId,
      metadata: metadata,
    );
  }
}
