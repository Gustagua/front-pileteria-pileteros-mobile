import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../../../domain/entities/medicion.dart';

/// Widget para entrada de medición con visualización de estado por colores.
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
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header con nombre e indicador de estado
            _buildHeader(context, theme),
            const SizedBox(height: GustaguaSpacing.sm),
            // Input según tipo
            if (medicionTipo.isNumerico)
              _buildNumericoInput(context, theme)
            else if (medicionTipo.isEnum)
              _buildEnumInput(context, theme),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ThemeData theme) {
    final estado = _calcularEstado();
    final estadoColor = showStateIndicator 
        ? MedicionEstadoUtils.colorFromEstado(estado)
        : null;

    return Row(
      children: [
        // Icono con color de estado
        if (medicionTipo.icono != null) ...[
          Icon(
            _getIconData(medicionTipo.icono!),
            size: 20,
            color: estadoColor ?? theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
        ],
        // Nombre
        Expanded(
          child: Text(
            medicionTipo.nombre,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        // Badge de unidad
        if (medicionTipo.unidad != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              medicionTipo.unidad!,
              style: theme.textTheme.labelSmall,
            ),
          ),
        // Indicador de estado
        if (showStateIndicator && _hasValue()) ...[
          const SizedBox(width: 8),
          _buildEstadoIndicator(estado, estadoColor),
        ],
      ],
    );
  }

  Widget _buildNumericoInput(BuildContext context, ThemeData theme) {
    final controller = TextEditingController(
      text: valorNumerico?.toString() ?? '',
    );
    // Evitar que el cursor salte al final cada vez
    controller.selection = TextSelection.fromPosition(
      TextPosition(offset: controller.text.length),
    );

    return TextFormField(
      controller: controller,
      enabled: enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
      ],
      decoration: InputDecoration(
        hintText: _getHintText(),
        helperText: showHelperText ? medicionTipo.helperText : null,
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
        prefixIcon: Icon(
          _getIconData(medicionTipo.icono ?? 'straighten'),
          color: _getInputColor(),
        ),
        suffixText: medicionTipo.unidad,
      ),
      onChanged: (text) {
        final parsed = double.tryParse(text);
        onNumericoChanged?.call(parsed);
      },
    );
  }

  Widget _buildEnumInput(BuildContext context, ThemeData theme) {
    final valores = medicionTipo.enumValores ?? [];
    if (valores.isEmpty) {
      return const Text('Sin opciones configuradas');
    }

    return Wrap(
      spacing: GustaguaSpacing.xs,
      runSpacing: GustaguaSpacing.xs,
      children: valores.asMap().entries.map((entry) {
        final index = entry.key;
        final valor = entry.value;
        final isSelected = valorEnum == valor;
        final color = _getEnumColor(index, valores.length);

        return ChoiceChip(
          label: Text(_formatEnumLabel(valor)),
          selected: isSelected,
          onSelected: enabled
              ? (_) => onEnumChanged?.call(isSelected ? null : valor)
              : null,
          selectedColor: color.withValues(alpha: 0.3),
          labelStyle: TextStyle(
            color: isSelected 
                ? color 
                : theme.colorScheme.onSurface.withValues(alpha: 0.7),
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
          side: BorderSide(
            color: isSelected ? color : theme.colorScheme.outline,
            width: isSelected ? 2 : 1,
          ),
        );
      }).toList(),
    );
  }

  Widget _buildEstadoIndicator(MedicionEstado estado, Color? color) {
    if (color == null || estado == MedicionEstado.sinDato) {
      return const SizedBox.shrink();
    }

    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.4),
            blurRadius: 4,
            spreadRadius: 1,
          ),
        ],
      ),
    );
  }

  MedicionEstado _calcularEstado() {
    if (medicionTipo.isNumerico && valorNumerico != null) {
      return medicionTipo.calcularEstado(valorNumerico);
    }
    if (medicionTipo.isEnum && valorEnum != null) {
      // Para enums, mapear posición a estado
      final valores = medicionTipo.enumValores ?? [];
      final index = valores.indexOf(valorEnum!);
      if (index >= 0) {
        return _mapEnumIndexToEstado(index, valores.length);
      }
    }
    return MedicionEstado.sinDato;
  }

  MedicionEstado _mapEnumIndexToEstado(int index, int total) {
    // Mapeo simple: 0=critico, 1=warning bajo, 2=warning alto, 3=ideal, 4=ideal
    if (total <= 1) return MedicionEstado.ideal;
    final ratio = index / (total - 1);
    if (ratio <= 0.2) return MedicionEstado.criticoBajo;
    if (ratio <= 0.4) return MedicionEstado.warningBajo;
    if (ratio <= 0.6) return MedicionEstado.warningAlto;
    if (ratio <= 0.8) return MedicionEstado.ideal;
    return MedicionEstado.ideal; // Top value is also ideal
  }

  Color _getEnumColor(int index, int total) {
    if (total <= 1) return GustaguaColors.primaryCyan;
    final ratio = index / (total - 1);
    // Gradiente de rojo a verde usando colores de estado
    if (ratio <= 0.2) return GustaguaColors.estadoMuyMalo;
    if (ratio <= 0.4) return GustaguaColors.estadoMalo;
    if (ratio <= 0.6) return GustaguaColors.estadoRegular;
    if (ratio <= 0.8) return GustaguaColors.estadoBueno;
    return GustaguaColors.estadoExcelente;
  }

  bool _hasValue() {
    return valorNumerico != null || valorEnum != null;
  }

  String _getHintText() {
    final min = medicionTipo.valorMin;
    final max = medicionTipo.valorMax;
    if (min != null && max != null) {
      return '$min - $max';
    }
    return 'Valor';
  }

  Color? _getInputColor() {
    if (!_hasValue()) return null;
    final estado = _calcularEstado();
    return MedicionEstadoUtils.colorFromEstado(estado);
  }

  String _formatEnumLabel(String value) {
    // Convertir snake_case a Title Case
    return value
        .replaceAll('_', ' ')
        .split(' ')
        .map((word) => word.isNotEmpty
            ? '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}'
            : '')
        .join(' ');
  }

  IconData _getIconData(String iconName) {
    // Mapeo básico de nombres de icono a IconData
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

/// Widget para mostrar el estado de piscina con chips seleccionables.
/// Versión específica para el campo estado_piscina del legacy.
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

  static const List<String> _estadosTexto = [
    'Muy malo',
    'Malo',
    'Regular',
    'Bueno',
    'Excelente',
  ];

  static const List<Color> _estadosColores = [
    GustaguaColors.estadoMuyMalo,
    GustaguaColors.estadoMalo,
    GustaguaColors.estadoRegular,
    GustaguaColors.estadoBueno,
    GustaguaColors.estadoExcelente,
  ];

  @override
  Widget build(BuildContext context) {
    if (isChip) {
      return _buildChip();
    }
    return _buildSelector(context);
  }

  Widget _buildChip() {
    if (estado == null || estado! < 0 || estado! >= _estadosTexto.length) {
      return const Chip(label: Text('Sin estado'));
    }
    return Chip(
      label: Text(_estadosTexto[estado!]),
      backgroundColor: _estadosColores[estado!].withValues(alpha: 0.3),
      side: BorderSide(color: _estadosColores[estado!]),
    );
  }

  Widget _buildSelector(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.pool,
                  size: 20,
                  color: estado != null && estado! >= 0 && estado! < _estadosColores.length
                      ? _estadosColores[estado!]
                      : theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  'Estado de la Piscina',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                if (estado != null)
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: _estadosColores[estado!],
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            Wrap(
              spacing: GustaguaSpacing.xs,
              runSpacing: GustaguaSpacing.xs,
              children: List.generate(_estadosTexto.length, (index) {
                final isSelected = estado == index;
                return ChoiceChip(
                  label: Text(_estadosTexto[index]),
                  selected: isSelected,
                  onSelected: enabled
                      ? (_) => onChanged?.call(isSelected ? null : index)
                      : null,
                  selectedColor: _estadosColores[index].withValues(alpha: 0.3),
                  labelStyle: TextStyle(
                    color: isSelected
                        ? _estadosColores[index]
                        : theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
                  side: BorderSide(
                    color: isSelected
                        ? _estadosColores[index]
                        : theme.colorScheme.outline,
                    width: isSelected ? 2 : 1,
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }
}
