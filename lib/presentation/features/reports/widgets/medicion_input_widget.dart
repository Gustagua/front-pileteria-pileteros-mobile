import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../../../domain/entities/medicion.dart';

/// Widget para entrada de medición con visualización de estado por colores.
///
/// Este widget es específico de GPG Mobile y usa [MedicionTipo] del dominio.
/// Internamente delega a los widgets genéricos de gustagua_ui.
///
/// Soporta dos tipos de medición:
/// - Numérico: Campo de texto con validación de rango
/// - Enum: Chips seleccionables (ej: Muy malo, Malo, Regular, Bueno, Excelente)
class MedicionInputWidget extends StatelessWidget {
  const MedicionInputWidget({
    super.key,
    required this.medicionTipo,
    this.valorNumerico,
    this.valorEnum,
    this.onNumericoChanged,
    this.onEnumChanged,
    this.enabled = true,
    this.showHelperText = true,
    this.showStateIndicator = true,
  });

  final MedicionTipo medicionTipo;
  final double? valorNumerico;
  final String? valorEnum;
  final ValueChanged<double?>? onNumericoChanged;
  final ValueChanged<String?>? onEnumChanged;
  final bool enabled;
  final bool showHelperText;
  final bool showStateIndicator;

  @override
  Widget build(BuildContext context) {
    if (medicionTipo.isNumerico) {
      return MedicionNumericaInput(
        label: medicionTipo.nombre,
        valor: valorNumerico,
        onChanged: onNumericoChanged,
        rangos: _convertRangos(medicionTipo.rangos),
        unidad: medicionTipo.unidad,
        icono: _getIconData(medicionTipo.icono),
        helperText: showHelperText ? medicionTipo.helperText : null,
        enabled: enabled,
        showStateIndicator: showStateIndicator,
      );
    }

    if (medicionTipo.isEnum) {
      return MedicionEnumInput(
        label: medicionTipo.nombre,
        opciones: medicionTipo.enumValores ?? [],
        valorSeleccionado: valorEnum,
        onChanged: onEnumChanged,
        icono: _getIconData(medicionTipo.icono),
        enabled: enabled,
        showStateIndicator: showStateIndicator,
      );
    }

    // Fallback para tipos no soportados
    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Text('Tipo de medición no soportado: ${medicionTipo.tipoValor}'),
      ),
    );
  }

  /// Convierte MedicionRangos del core a MedicionRangosConfig del UI.
  MedicionRangosConfig? _convertRangos(MedicionRangos? rangos) {
    if (rangos == null) return null;
    return MedicionRangosConfig(
      valorMin: rangos.valorMin,
      valorMax: rangos.valorMax,
      rangoCriticoBajo: rangos.rangoCriticoBajo,
      rangoWarningBajo: rangos.rangoWarningBajo,
      rangoIdealMin: rangos.rangoIdealMin,
      rangoIdealMax: rangos.rangoIdealMax,
      rangoWarningAlto: rangos.rangoWarningAlto,
      rangoCriticoAlto: rangos.rangoCriticoAlto,
    );
  }

  IconData? _getIconData(String? iconName) {
    if (iconName == null) return null;
    switch (iconName.toLowerCase()) {
      case 'science':
        return Icons.science;
      case 'water_drop':
        return Icons.water_drop;
      case 'thermostat':
        return Icons.thermostat;
      case 'water':
        return Icons.water;
      case 'settings':
        return Icons.settings;
      case 'pool':
        return Icons.pool;
      case 'check_circle':
        return Icons.check_circle;
      case 'straighten':
      default:
        return Icons.straighten;
    }
  }
}

/// Widget para mostrar/seleccionar el estado de piscina.
/// 
/// Wrapper sobre [EstadoPiscinaSelector] de gustagua_ui para
/// mantener compatibilidad con código existente de GPG Mobile.
class EstadoPiscinaWidget extends StatelessWidget {
  const EstadoPiscinaWidget({
    super.key,
    this.estado,
    this.onChanged,
    this.isChip = false,
    this.enabled = true,
  });

  final int? estado;
  final ValueChanged<int?>? onChanged;
  final bool isChip;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (isChip) {
      return EstadoPiscinaChip(estado: estado);
    }
    
    return EstadoPiscinaSelector(
      estado: estado,
      onChanged: onChanged,
      enabled: enabled,
    );
  }
}
