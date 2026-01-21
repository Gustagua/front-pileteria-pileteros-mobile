import 'package:hive/hive.dart';

import 'hive_model_contract.dart';

part 'propiedad_medicion_model.g.dart';

/// Modelo Hive para relación propiedad ↔ medición.
///
/// Define qué mediciones habilita cada propiedad de piscina.
/// Si el registro existe, la propiedad habilita esa medición.
@HiveType(typeId: 24)
class PropiedadMedicionModel extends HiveObject with SyncableModel {
  @HiveField(0)
  final int propiedadId;

  @HiveField(1)
  final int medicionTipoId;

  /// Si es obligatorio completar esta medición en reportes.
  @HiveField(2)
  final bool obligatoria;

  /// Orden de display.
  @HiveField(3)
  final int orden;

  /// Override de rangos para esta combinación (JSON serializado).
  /// Permite que una propiedad específica tenga rangos diferentes
  /// a los del medicion_tipo base.
  @HiveField(4)
  final String? rangosOverrideJson;

  @HiveField(5)
  @override
  final DateTime updatedAt;

  PropiedadMedicionModel({
    required this.propiedadId,
    required this.medicionTipoId,
    this.obligatoria = false,
    this.orden = 0,
    this.rangosOverrideJson,
    required this.updatedAt,
  });

  /// Crea desde JSON de Supabase.
  factory PropiedadMedicionModel.fromJson(Map<String, dynamic> json) {
    return PropiedadMedicionModel(
      propiedadId: json['propiedad_id'] as int,
      medicionTipoId: json['medicion_tipo_id'] as int,
      obligatoria: (json['obligatoria'] as bool?) ?? false,
      orden: (json['orden'] as int?) ?? 0,
      rangosOverrideJson: json['rangos_override'] != null 
          ? json['rangos_override'].toString() 
          : null,
      updatedAt: json['created_at'] != null 
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
    );
  }

  /// Key para almacenar en Hive.
  static String keyFor(int propiedadId, int medicionTipoId) =>
      'propiedad_medicion:$propiedadId:$medicionTipoId';

  String get hiveKey => keyFor(propiedadId, medicionTipoId);
}
