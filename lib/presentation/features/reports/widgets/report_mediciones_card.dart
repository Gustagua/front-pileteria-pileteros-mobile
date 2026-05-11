import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import '../viewmodels/report_form_viewmodel.dart';

/// Card de mediciones para el formulario de reporte.
///
/// Muestra campos dinámicos basados en los tipos de medición configurados
/// en el catálogo. Si no hay tipos de medición, no muestra campos.
class ReportMedicionesCard extends StatelessWidget {
  const ReportMedicionesCard({
    super.key,
    required this.viewModel,
  });

  final ReportFormViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.science, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Mediciones',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),

            ...viewModel.medicionTipos.map(
              (medicion) => Padding(
                padding: const EdgeInsets.only(bottom: GustaguaSpacing.md),
                child: _MedicionField(
                  viewModel: viewModel,
                  medicion: medicion,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MedicionField extends StatelessWidget {
  const _MedicionField({
    required this.viewModel,
    required this.medicion,
  });

  final ReportFormViewModel viewModel;
  final MedicionTipo medicion;

  @override
  Widget build(BuildContext context) {
    if (medicion.unidad == '%') {
      return _PercentageSliderField(
        viewModel: viewModel,
        medicion: medicion,
      );
    }
    return _buildTextField(context);
  }

  Widget _buildTextField(BuildContext context) {
    final currentValue = viewModel.getMedicionValue(medicion.id);

    return TextFormField(
      initialValue: currentValue?.toString(),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        DecimalInputFormatter(),
      ],
      decoration: InputDecoration(
        labelText: medicion.nombre,
        helperText: medicion.helperText,
        suffixText: medicion.unidad,
        prefixIcon: const Icon(Icons.straighten),
        border: const OutlineInputBorder(),
      ),
      onChanged: (text) {
        final normalized = text.replaceAll(',', '.');
        final parsed = double.tryParse(normalized);
        viewModel.setMedicionValue(medicion.id, parsed);
      },
    );
  }
}

class _PercentageSliderField extends StatefulWidget {
  const _PercentageSliderField({
    required this.viewModel,
    required this.medicion,
  });

  final ReportFormViewModel viewModel;
  final MedicionTipo medicion;

  @override
  State<_PercentageSliderField> createState() => _PercentageSliderFieldState();
}

class _PercentageSliderFieldState extends State<_PercentageSliderField> {
  late double _localValue;
  late TextEditingController _textController;
  bool _isDragging = false;

  @override
  void initState() {
    super.initState();
    final stored = widget.viewModel.getMedicionValue(widget.medicion.id) ?? 0;
    _localValue = _snap(stored);
    _textController = TextEditingController(text: _localValue.toInt().toString());
  }

  @override
  void didUpdateWidget(_PercentageSliderField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging) {
      final stored = widget.viewModel.getMedicionValue(widget.medicion.id) ?? 0;
      final snapped = _snap(stored);
      if (snapped != _localValue) {
        _localValue = snapped;
        _textController.text = snapped.toInt().toString();
      }
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  double _snap(double v) => (v.clamp(0, 100) / 5).round() * 5.0;

  void _commitValue(double value) {
    final snapped = _snap(value);
    widget.viewModel.setMedicionValue(widget.medicion.id, snapped);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InputDecorator(
      decoration: InputDecoration(
        labelText: widget.medicion.nombre,
        helperText: widget.medicion.helperText,
        prefixIcon: const Icon(Icons.straighten),
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: GustaguaSpacing.sm,
          vertical: GustaguaSpacing.xs,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
              ),
              child: Slider(
                value: _localValue,
                min: 0,
                max: 100,
                divisions: 20,
                label: '${_localValue.toInt()}%',
                onChangeStart: (_) => _isDragging = true,
                onChanged: (value) {
                  setState(() {
                    _localValue = _snap(value);
                    _textController.text = _localValue.toInt().toString();
                  });
                },
                onChangeEnd: (value) {
                  _isDragging = false;
                  _commitValue(value);
                },
              ),
            ),
          ),
          const SizedBox(width: GustaguaSpacing.sm),
          SizedBox(
            width: 72,
            child: TextField(
              controller: _textController,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                _MaxValueFormatter(100),
              ],
              decoration: InputDecoration(
                suffixText: '%',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              onChanged: (text) {
                final parsed = int.tryParse(text);
                if (parsed != null) {
                  final clamped = parsed.clamp(0, 100).toDouble();
                  final snapped = _snap(clamped);
                  setState(() => _localValue = snapped);
                }
              },
              onSubmitted: (text) {
                final parsed = int.tryParse(text);
                if (parsed != null) {
                  final snapped = _snap(parsed.clamp(0, 100).toDouble());
                  setState(() {
                    _localValue = snapped;
                    _textController.text = snapped.toInt().toString();
                  });
                  _commitValue(snapped);
                }
              },
              onTapOutside: (_) {
                FocusScope.of(context).unfocus();
                final parsed = int.tryParse(_textController.text);
                if (parsed != null) {
                  final snapped = _snap(parsed.clamp(0, 100).toDouble());
                  setState(() {
                    _localValue = snapped;
                    _textController.text = snapped.toInt().toString();
                  });
                  _commitValue(snapped);
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Limita el valor numérico ingresado a un máximo.
class _MaxValueFormatter extends TextInputFormatter {
  _MaxValueFormatter(this.max);
  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;
    final parsed = int.tryParse(newValue.text);
    if (parsed == null) return oldValue;
    if (parsed > max) {
      return TextEditingValue(
        text: max.toString(),
        selection: TextSelection.collapsed(offset: max.toString().length),
      );
    }
    return newValue;
  }
}