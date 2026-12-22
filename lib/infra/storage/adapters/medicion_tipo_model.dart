import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'medicion_tipo_model.g.dart';

/// Modelo Hive para tipos de medición con rangos configurables.
///
/// Catálogo de mediciones (pH, cloro, temperatura, etc.) con rangos
/// para visualización por colores (crítico/warning/ideal).
@HiveType(typeId: 54)
class MedicionTipoModel extends HiveObject with SyncableModel {
  @HiveField(0)
  final int id;

  @HiveField(1)
  final String codigo;

  @HiveField(2)
  final String nombre;

  @HiveField(3)
  final String? unidad;

  /// Tipo de valor: 'numerico' | 'enum'
  @HiveField(4)
  final String tipoValor;

  /// Valores posibles si tipoValor == 'enum'
  @HiveField(5)
  final List<String>? enumValores;

  @HiveField(6)
  final double? valorMin;

  @HiveField(7)
  final double? valorMax;

  // Rangos para cálculo de estado (6 niveles)
  @HiveField(8)
  final double? rangoCriticoBajo;

  @HiveField(9)
  final double? rangoWarningBajo;

  @HiveField(10)
  final double? rangoIdealMin;

  @HiveField(11)
  final double? rangoIdealMax;

  @HiveField(12)
  final double? rangoWarningAlto;

  @HiveField(13)
  final double? rangoCriticoAlto;

  @HiveField(14)
  final String? icono;

  @HiveField(15)
  final int orden;

  @HiveField(16)
  final bool activo;

  @HiveField(17)
  @override
  final DateTime updatedAt;

  @HiveField(18)
  final DateTime createdAt;

  MedicionTipoModel({
    required this.id,
    required this.codigo,
    required this.nombre,
    this.unidad,
    required this.tipoValor,
    this.enumValores,
    this.valorMin,
    this.valorMax,
    this.rangoCriticoBajo,
    this.rangoWarningBajo,
    this.rangoIdealMin,
    this.rangoIdealMax,
    this.rangoWarningAlto,
    this.rangoCriticoAlto,
    this.icono,
    this.orden = 0,
    this.activo = true,
    required this.updatedAt,
    required this.createdAt,
  });

  /// Crea desde JSON de Supabase.
  factory MedicionTipoModel.fromJson(Map<String, dynamic> json) {
    return MedicionTipoModel(
      id: json['id'] as int,
      codigo: json['codigo'] as String,
      nombre: json['nombre'] as String,
      unidad: json['unidad'] as String?,
      tipoValor: json['tipo_dato'] as String,
      enumValores: (json['opciones_enum'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList(),
      valorMin: (json['valor_min'] as num?)?.toDouble(),
      valorMax: (json['valor_max'] as num?)?.toDouble(),
      rangoCriticoBajo: (json['rango_critico_bajo'] as num?)?.toDouble(),
      rangoWarningBajo: (json['rango_warning_bajo'] as num?)?.toDouble(),
      rangoIdealMin: (json['rango_ideal_min'] as num?)?.toDouble(),
      rangoIdealMax: (json['rango_ideal_max'] as num?)?.toDouble(),
      rangoWarningAlto: (json['rango_warning_alto'] as num?)?.toDouble(),
      rangoCriticoAlto: (json['rango_critico_alto'] as num?)?.toDouble(),
      icono: json['icono'] as String?,
      orden: (json['orden'] as int?) ?? 0,
      activo: (json['activo'] as bool?) ?? true,
      updatedAt: DateTime.parse(json['updated_at'] as String),
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  /// Verifica si es un tipo numérico.
  bool get isNumerico => tipoValor == 'numerico' || tipoValor == 'decimal' || tipoValor == 'integer';

  /// Verifica si es un tipo enum.
  bool get isEnum => tipoValor == 'enum';

  /// Verifica si tiene rangos de estado configurados.
  bool get hasRangos =>
      rangoCriticoBajo != null ||
      rangoWarningBajo != null ||
      rangoIdealMin != null ||
      rangoIdealMax != null ||
      rangoWarningAlto != null ||
      rangoCriticoAlto != null;

  /// Convierte a MedicionRangos de gustagua_core para calcular estado.
  MedicionRangos toRangos() {
    return MedicionRangos(
      valorMin: valorMin,
      valorMax: valorMax,
      rangoCriticoBajo: rangoCriticoBajo,
      rangoWarningBajo: rangoWarningBajo,
      rangoIdealMin: rangoIdealMin,
      rangoIdealMax: rangoIdealMax,
      rangoWarningAlto: rangoWarningAlto,
      rangoCriticoAlto: rangoCriticoAlto,
    );
  }

  /// Calcula el estado de un valor usando este tipo de medición.
  MedicionEstado calcularEstado(double? valor) {
    return MedicionEstadoUtils.calcularEstado(valor, toRangos());
  }

  /// Key para almacenar en Hive.
  static String keyFor(int id) => 'medicion_tipo:$id';
  String get hiveKey => keyFor(id);
}
