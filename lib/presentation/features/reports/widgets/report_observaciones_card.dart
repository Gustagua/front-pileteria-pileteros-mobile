import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../viewmodels/report_form_viewmodel.dart';

/// Card de observaciones para el formulario de reporte.
class ReportObservacionesCard extends StatelessWidget {
  const ReportObservacionesCard({
    super.key,
    required this.viewModel,
    required this.controller,
  });

  final ReportFormViewModel viewModel;
  final TextEditingController controller;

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
                const Icon(Icons.note, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Observaciones',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),
            TextField(
              controller: controller,
              maxLines: 4,
              decoration: const InputDecoration(
                hintText: 'Observaciones generales del servicio...',
                border: OutlineInputBorder(),
              ),
              onChanged: viewModel.setObservacionGeneral,
            ),
          ],
        ),
      ),
    );
  }
}
