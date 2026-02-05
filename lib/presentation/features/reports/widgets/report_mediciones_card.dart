import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import '../viewmodels/report_form_viewmodel.dart';

/// Card de mediciones para el formulario de reporte.
///
/// Muestra campos dinámicos basados en las propiedades de la piscina,
/// o campos genéricos si no hay propiedades configuradas.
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

            // Si hay tipos de medición configurados, mostrarlos
            if (viewModel.medicionTipos.isNotEmpty)
              ...viewModel.medicionTipos.map(
                (medicion) => Padding(
                  padding: const EdgeInsets.only(bottom: GustaguaSpacing.md),
                  child: _MedicionField(
                    viewModel: viewModel,
                    medicion: medicion,
                  ),
                ),
              )
            else
              // Mediciones genéricas si no hay propiedades
              const Column(
                children: [
                  _GenericMedicionField(
                    label: 'pH',
                    hint: 'Valor ideal: 7.2 - 7.6',
                    icon: Icons.science,
                  ),
                  SizedBox(height: GustaguaSpacing.md),
                  _GenericMedicionField(
                    label: 'Cloro libre (ppm)',
                    hint: 'Valor ideal: 1.0 - 3.0',
                    icon: Icons.water_drop,
                  ),
                ],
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

class _GenericMedicionField extends StatelessWidget {
  const _GenericMedicionField({
    required this.label,
    required this.hint,
    required this.icon,
  });

  final String label;
  final String hint;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
      ],
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        prefixIcon: Icon(icon),
        border: const OutlineInputBorder(),
      ),
    );
  }
}
