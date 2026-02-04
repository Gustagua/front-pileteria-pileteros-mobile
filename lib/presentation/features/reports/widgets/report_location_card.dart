import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../viewmodels/report_form_viewmodel.dart';

/// Card de información de ubicación para el formulario de reporte.
class ReportLocationCard extends StatelessWidget {
  const ReportLocationCard({
    super.key,
    required this.viewModel,
  });

  final ReportFormViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final piscina = viewModel.piscina;

    if (piscina == null) return const SizedBox.shrink();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ubicación',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: GustaguaSpacing.md),

            // Piscina
            _InfoField(
              label: 'Piscina',
              value: piscina.nombre,
              icon: Icons.pool,
            ),

            if (piscina.ubicacion != null) ...[
              const SizedBox(height: GustaguaSpacing.sm),
              _InfoField(
                label: 'Ubicación',
                value: piscina.ubicacion!,
                icon: Icons.location_on_outlined,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoField extends StatelessWidget {
  const _InfoField({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(GustaguaSpacing.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(GustaguaRadius.sm),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: GustaguaSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
