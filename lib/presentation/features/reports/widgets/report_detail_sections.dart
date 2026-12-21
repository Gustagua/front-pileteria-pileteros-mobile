import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

// Secciones de solo lectura de la vista de detalle de un reporte.
// Cada tarjeta recibe lo que muestra: no leen servicios ni estado de la vista.

/// Datos generales: hotel, piscina, fecha, hora y piletero.
class ReportDetailInfoCard extends StatelessWidget {
  const ReportDetailInfoCard({super.key, required this.reporte});

  final Reporte reporte;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hotelNombre = reporte.cuentaNombre ?? 'Hotel desconocido';
    final piscinaNombre =
        reporte.piscinaNombre ?? 'Piscina #${reporte.piscinaId}';
    final pileteroNombre = reporte.pileteroNombre ?? 'Piletero';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Hotel y piscina
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.hotel,
                    color: theme.colorScheme.primary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hotelNombre,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        piscinaNombre,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Divider(color: theme.dividerColor),
            const SizedBox(height: 12),

            // Fecha y hora
            _buildInfoRow(
              theme,
              Icons.calendar_today,
              'Fecha',
              _formatFullDate(reporte.realizadoEn),
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              theme,
              Icons.access_time,
              'Hora',
              _formatTime(reporte.realizadoEn),
            ),
            const SizedBox(height: 8),
            _buildInfoRow(theme, Icons.person, 'Piletero', pileteroNombre),
          ],
        ),
      ),
    );
  }
}

/// Mediciones del reporte, con color según el rango de cada una.
class ReportDetailMedicionesCard extends StatelessWidget {
  const ReportDetailMedicionesCard({super.key, required this.reporte});

  final Reporte reporte;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.science, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Mediciones',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Mediciones en fila compacta con colores
            // Usa getters helper del modelo (ph, cloroLibre, salPpm, temperatura, produccionCloro)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (reporte.ph != null)
                  _buildCompactMedicion(
                    theme,
                    'pH',
                    reporte.ph!.toStringAsFixed(1),
                    _getPhColor(reporte.ph!),
                  ),
                if (reporte.cloroLibre != null)
                  _buildCompactMedicion(
                    theme,
                    'Cloro',
                    '${reporte.cloroLibre!.toStringAsFixed(1)} ppm',
                    _getCloroColor(reporte.cloroLibre!),
                  ),
                if (reporte.salPpm != null)
                  _buildCompactMedicion(
                    theme,
                    'Sal',
                    '${reporte.salPpm!.toInt()} ppm',
                    _getSalColor(reporte.salPpm!),
                  ),
                if (reporte.temperatura != null)
                  _buildCompactMedicion(
                    theme,
                    'Temp',
                    '${reporte.temperatura!.toStringAsFixed(1)} °C',
                    _getTempColor(reporte.temperatura!),
                  ),
                if (reporte.produccionCloro != null)
                  _buildCompactMedicion(
                    theme,
                    'Prod.',
                    '${reporte.produccionCloro}%',
                    theme.colorScheme.secondary,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Estado de la piscina informado en el reporte.
class ReportDetailEstadoCard extends StatelessWidget {
  const ReportDetailEstadoCard({super.key, required this.reporte});

  final Reporte reporte;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // El estado de piscina ahora viene directamente del campo estado del reporte
    final estadoValor = reporte.estado.intValue;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.water, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Estado de la piscina',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            EstadoPiscinaChip(estado: estadoValor),
          ],
        ),
      ),
    );
  }
}

/// Observaciones del piletero.
class ReportDetailObservacionesCard extends StatelessWidget {
  const ReportDetailObservacionesCard({super.key, required this.reporte});

  final Reporte reporte;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.notes, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Observaciones',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.dividerColor),
              ),
              child: Text(
                reporte.observaciones!,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Estado de revisión del reporte (pendiente o revisado).
class ReportDetailRevisionCard extends StatelessWidget {
  const ReportDetailRevisionCard({super.key, required this.reporte});

  final Reporte reporte;

  @override
  Widget build(BuildContext context) {
    final revisado = reporte.revisorId != null;

    if (!revisado) {
      return Card(
        color: Colors.orange.withValues(alpha: 0.1),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.pending, color: Colors.orange.shade700),
              const SizedBox(width: 12),
              Text(
                'Pendiente de revisión',
                style: TextStyle(
                  color: Colors.orange.shade700,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      color: Colors.green.withValues(alpha: 0.1),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            const Icon(Icons.verified, color: Colors.green),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Revisado${reporte.revisadoEn != null ? ' el ${_formatFullDate(reporte.revisadoEn!)}' : ''}',
                style: const TextStyle(
                  color: Colors.green,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _buildCompactMedicion(
  ThemeData theme,
  String label,
  String value,
  Color color,
) {
  return Container(
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: 0.3)),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
            fontSize: 11,
          ),
        ),
      ],
    ),
  );
}

Widget _buildInfoRow(
  ThemeData theme,
  IconData icon,
  String label,
  String value,
) {
  return Row(
    children: [
      Icon(
        icon,
        size: 18,
        color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
      ),
      const SizedBox(width: 10),
      Text(
        '$label: ',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
      Expanded(
        child: Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    ],
  );
}

Color _getPhColor(double ph) {
  if (ph >= 7.2 && ph <= 7.6) return Colors.green;
  if (ph >= 7.0 && ph <= 7.8) return Colors.orange;
  return Colors.red;
}

Color _getCloroColor(double cloro) {
  if (cloro >= 1.0 && cloro <= 3.0) return Colors.green;
  if (cloro >= 0.5 && cloro <= 4.0) return Colors.orange;
  return Colors.red;
}

Color _getSalColor(double sal) {
  if (sal >= 3000 && sal <= 3500) return Colors.green;
  if (sal >= 2800 && sal <= 4000) return Colors.orange;
  return Colors.red;
}

Color _getTempColor(double temp) {
  if (temp >= 26 && temp <= 30) return Colors.green;
  if (temp >= 24 && temp <= 32) return Colors.orange;
  return Colors.red;
}

String _formatFullDate(DateTime fecha) {
  return '${fecha.day.toString().padLeft(2, '0')}/'
      '${fecha.month.toString().padLeft(2, '0')}/'
      '${fecha.year}';
}

String _formatTime(DateTime fecha) {
  return '${fecha.hour.toString().padLeft(2, '0')}:'
      '${fecha.minute.toString().padLeft(2, '0')}';
}
