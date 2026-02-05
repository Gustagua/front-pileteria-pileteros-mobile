import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

/// Card de fecha y hora para el formulario de reporte.
class ReportDateTimeCard extends StatelessWidget {
  const ReportDateTimeCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Row(
          children: [
            const Icon(
              Icons.schedule,
              color: GustaguaColors.primaryCyan,
              size: 24,
            ),
            const SizedBox(width: GustaguaSpacing.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Fecha y Hora',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  _formatDateTime(now),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatDateTime(DateTime dateTime) {
    return '${dateTime.day.toString().padLeft(2, '0')}/'
        '${dateTime.month.toString().padLeft(2, '0')}/'
        '${dateTime.year} '
        '${dateTime.hour.toString().padLeft(2, '0')}:'
        '${dateTime.minute.toString().padLeft(2, '0')}';
  }
}
