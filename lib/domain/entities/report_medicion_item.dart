import 'package:equatable/equatable.dart';
import 'package:gustagua_core/gustagua_core.dart';

/// Item de medición en un reporte draft (local).
///
/// Diferente de `ReporteMedicion` del core que es para datos ya guardados.
/// Este modelo es para edición local con estado calculado.
class ReportMedicionItem extends Equatable {
  const ReportMedicionItem({
    required this.medicionTipoId,
    required this.medicionNombre,
    this.unidad,
    this.valorNumerico,
    this.valorEnum,
    this.observacion,
    this.estado = MedicionEstado.sinDato,
  });

  final int medicionTipoId;
  final String medicionNombre;
  final String? unidad;
  final double? valorNumerico;
  final String? valorEnum;
  final String? observacion;
  final MedicionEstado estado;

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
