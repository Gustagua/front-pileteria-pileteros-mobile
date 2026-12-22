import 'package:flutter/material.dart';

/// Aviso de fotos del reporte que todavía no llegaron al servidor y no están en
/// este teléfono. Textos de la web (contrato de sincronización §3).
class PendingPhotosNotice extends StatelessWidget {
  const PendingPhotosNotice({
    super.key,
    required this.pending,
    required this.total,
  });

  final int pending;

  /// Fotos que el reporte espera (las descartadas no cuentan).
  final int total;

  @override
  Widget build(BuildContext context) {
    final of = total == 1 ? 'de 1 foto' : 'de $total fotos';
    return _PhotoNotice(
      icon: Icons.cloud_upload_outlined,
      title: pending == 1 ? 'Falta 1 $of' : 'Faltan $pending $of',
      body:
          'Las fotos se muestran cuando el teléfono del piletero las sube. '
          'Volvé a abrir el reporte más tarde.',
    );
  }
}

/// Aviso de fotos que el piletero descartó con constancia.
class DiscardedPhotosNotice extends StatelessWidget {
  const DiscardedPhotosNotice({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return _PhotoNotice(
      icon: Icons.image_not_supported_outlined,
      title: count == 1
          ? '1 foto no se pudo enviar'
          : '$count fotos no se pudieron enviar',
      body: count == 1
          ? 'El piletero la descartó desde su teléfono.'
          : 'El piletero las descartó desde su teléfono.',
    );
  }
}

class _PhotoNotice extends StatelessWidget {
  const _PhotoNotice({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
