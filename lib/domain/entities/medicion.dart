import 'package:equatable/equatable.dart';
import 'package:gustagua_core/gustagua_core.dart';

/// Tipo de medición del catálogo (pH, cloro, temperatura, etc).
class MedicionTipo extends Equatable {
  final int id;
  final String codigo;
  final String nombre;
  final String? unidad;
  final String tipoValor; // 'numerico' | 'enum'
  final List<String>? enumValores;
  final double? valorMin;
  final double? valorMax;
  final MedicionRangos? rangos;
  final String? icono;
  final int orden;
  final bool activo;

  const MedicionTipo({
    required this.id,
    required this.codigo,
    required this.nombre,
    this.unidad,
    required this.tipoValor,
    this.enumValores,
    this.valorMin,
    this.valorMax,
    this.rangos,
    this.icono,
    this.orden = 0,
    this.activo = true,
  });

  /// Verifica si es un tipo numérico.
  bool get isNumerico =>
      tipoValor == 'numerico' || tipoValor == 'decimal' || tipoValor == 'integer';

  /// Verifica si es un tipo enum.
  bool get isEnum => tipoValor == 'enum';

  /// Verifica si tiene rangos configurados.
  bool get hasRangos => rangos != null && (
      rangos!.rangoCriticoBajo != null ||
      rangos!.rangoWarningBajo != null ||
      rangos!.rangoIdealMin != null ||
      rangos!.rangoIdealMax != null ||
      rangos!.rangoWarningAlto != null ||
      rangos!.rangoCriticoAlto != null);

  /// Calcula el estado de un valor usando los rangos configurados.
  MedicionEstado calcularEstado(double? valor) {
    if (rangos == null) return MedicionEstado.sinDato;
    return MedicionEstadoUtils.calcularEstado(valor, rangos!);
  }

  /// Obtiene el texto de ayuda con el rango ideal.
  String? get helperText {
    if (!hasRangos || rangos == null) return null;
    final min = rangos!.rangoIdealMin;
    final max = rangos!.rangoIdealMax;
    if (min != null && max != null) {
      final unit = unidad != null ? ' $unidad' : '';
      return 'Valor ideal: $min - $max$unit';
    }
    return null;
  }

  @override
  List<Object?> get props => [id, codigo, nombre, tipoValor, activo];
}

/// Relación entre propiedad y tipo de medición.
/// Define qué mediciones habilita cada propiedad de piscina.
class PropiedadMedicion extends Equatable {
  final int propiedadId;
  final int medicionTipoId;
  final bool obligatoria;
  final int orden;
  final MedicionRangos? rangosOverride;

  const PropiedadMedicion({
    required this.propiedadId,
    required this.medicionTipoId,
    this.obligatoria = false,
    this.orden = 0,
    this.rangosOverride,
  });

  @override
  List<Object?> get props => [propiedadId, medicionTipoId];
}

/// Item de medición en un reporte.
class ReportMedicionItem extends Equatable {
  final int medicionTipoId;
  final String medicionNombre;
  final String? unidad;
  final double? valorNumerico;
  final String? valorEnum;
  final String? observacion;
  final MedicionEstado estado;

  const ReportMedicionItem({
    required this.medicionTipoId,
    required this.medicionNombre,
    this.unidad,
    this.valorNumerico,
    this.valorEnum,
    this.observacion,
    this.estado = MedicionEstado.sinDato,
  });

  /// Verifica si tiene valor (numérico o enum).
  bool get hasValue => valorNumerico != null || valorEnum != null;

  /// Obtiene el valor formateado para display.
  String get displayValue {
    if (valorNumerico != null) {
      final formatted = valorNumerico!.toStringAsFixed(
        valorNumerico! == valorNumerico!.roundToDouble() ? 0 : 2,
      );
      return unidad != null ? '$formatted $unidad' : formatted;
    }
    if (valorEnum != null) {
      return valorEnum!;
    }
    return '-';
  }

  @override
  List<Object?> get props => [
    medicionTipoId,
    valorNumerico,
    valorEnum,
    estado,
  ];
}
