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
    final currentValue = viewModel.getMedicionValue(medicion.id);

    return TextFormField(
      initialValue: currentValue?.toString(),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
      ],
      decoration: InputDecoration(
        labelText: medicion.nombre,
        helperText: medicion.helperText,
        suffixText: medicion.unidad,
        prefixIcon: const Icon(Icons.straighten),
        border: const OutlineInputBorder(),
      ),
      onChanged: (text) {
        final parsed = double.tryParse(text);
        viewModel.setMedicionValue(medicion.id, parsed);
      },
    );
  }
}
