import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../viewmodels/report_form_viewmodel.dart';

/// Card de estado de piscina para el formulario de reporte.
///
/// Muestra un dropdown con los 5 estados posibles, cada uno con su color indicativo.
class ReportEstadoPiscinaCard extends StatelessWidget {
  const ReportEstadoPiscinaCard({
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
                const Icon(Icons.water, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Estado de la piscina *',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),
            DropdownButtonFormField<int>(
              decoration: InputDecoration(
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(GustaguaRadius.sm),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: GustaguaSpacing.md,
                  vertical: GustaguaSpacing.sm,
                ),
              ),
              value: viewModel.estadoPiscina,
              hint: const Text('Seleccione el estado'),
              items: ReportFormViewModel.estadosPiscina
                  .asMap()
                  .entries
                  .map(
                    (entry) => DropdownMenuItem(
                      value: entry.key,
                      child: Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            margin: const EdgeInsets.only(right: GustaguaSpacing.sm),
                            decoration: BoxDecoration(
                              color: _getEstadoColor(entry.key),
                              shape: BoxShape.circle,
                            ),
                          ),
                          Text(entry.value),
                        ],
                      ),
                    ),
                  )
                  .toList(),
              onChanged: viewModel.setEstadoPiscina,
              validator: (value) {
                if (value == null) {
                  return 'Debe seleccionar un estado';
                }
                return null;
              },
            ),
          ],
        ),
      ),
    );
  }

  Color _getEstadoColor(int estado) {
    switch (estado) {
      case 0:
        return Colors.red;
      case 1:
        return Colors.deepOrange;
      case 2:
        return Colors.orange;
      case 3:
        return Colors.lightGreen;
      case 4:
        return Colors.green;
      default:
        return Colors.grey;
    }
  }
}
