import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../sync/sync_overview.dart';
import '../../sync/widgets/sync_status_row.dart';

/// Card de reporte estilo legacy
/// Verifica si un ID de reporte es local (pendiente de subir).
bool _isLocalReportId(dynamic id) {
  return id.toString().startsWith('local_');
}

/// El texto que dice que una tarjeta de un reporte que solo está en el teléfono
/// abre la pantalla «Sincronización».
const String kReportCardViewSyncLabel = 'Ver envío';

class ReportCard extends StatelessWidget {
  const ReportCard({
    super.key,
    required this.reporte,
    required this.hotelNombre,
    required this.piscinaNombre,
    required this.onTap,
    this.syncGroup,
    this.isQueued = false,
  });

  final Reporte reporte;
  final String hotelNombre;
  final String piscinaNombre;
  final VoidCallback onTap;

  /// El reporte en la cola de envío, si todavía no terminó de llegar: de ahí
  /// sale su estado real («En el teléfono», «Enviando», «Enviado, faltan 2
  /// fotos», «Necesita atención»).
  final SyncGroup? syncGroup;

  /// El reporte está solo en el teléfono (el servidor todavía no lo tiene): no
  /// tiene número ni detalle, pero se puede tocar para ver su envío.
  final bool isQueued;

  /// Indica si este reporte es local (pendiente de subir a Supabase).
  bool get isPendingUpload => isQueued || _isLocalReportId(reporte.id);

  /// Se ve «apagada» (como deshabilitada) solo la tarjeta que no se puede
  /// tocar: un reporte solo en el teléfono se toca para ver su envío, así que
  /// va con los colores normales.
  bool get _isDimmed => isPendingUpload && !isQueued;

  /// Indica si este reporte ya fue revisado/finalizado.
  bool get isFinalized => reporte.revisorId != null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isHighContrast = _isHighContrastTheme(theme);
    final isTappable = isQueued || (!isPendingUpload && !isFinalized);
    final group = syncGroup;

    return Container(
      margin: const EdgeInsets.only(bottom: 16.0),
      child: Material(
        elevation: isHighContrast ? 8.0 : 4.0,
        borderRadius: BorderRadius.circular(12),
        color: _isDimmed
            ? theme.cardColor.withValues(alpha: 0.7)
            : theme.cardColor,
        child: InkWell(
          onTap: isTappable ? onTap : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(16.0),
            decoration: isHighContrast
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: theme.brightness == Brightness.dark
                          ? Colors.white
                          : Colors.black,
                      width: 2,
                    ),
                  )
                : null,
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.pool,
                          color: _isDimmed
                              ? theme.colorScheme.onSurface.withValues(
                                  alpha: 0.5,
                                )
                              : theme.colorScheme.primary,
                          size: isHighContrast ? 28 : 24,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$hotelNombre - $piscinaNombre',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: _isDimmed
                                  ? theme.colorScheme.onSurface.withValues(
                                      alpha: 0.6,
                                    )
                                  : null,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        // Sin estado real (reporte local sin cola) queda el aviso
                        // genérico de siempre; con estado real lo dice la fila
                        // de abajo.
                        if (isPendingUpload && group == null) ...[
                          const PendingUploadBadge(),
                          const SizedBox(width: 8),
                        ],
                        if (!isQueued)
                          Text(
                            isPendingUpload ? 'Pendiente' : '#${reporte.id}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: isPendingUpload
                                  ? theme.colorScheme.tertiary
                                  : theme.colorScheme.onSurface.withValues(
                                      alpha: 0.8,
                                    ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          Icons.schedule,
                          size: 16,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.7,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            _formatDate(reporte.realizadoEn),
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: isHighContrast
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (group != null) ...[
                      const SizedBox(height: 8),
                      ReportSyncStatusRow(group: group),
                    ],
                    if (isQueued) ...[
                      const SizedBox(height: 8),
                      ViewSyncHint(color: theme.colorScheme.primary),
                    ],
                    const SizedBox(height: 8),
                    // Chips de mediciones (usa MedicionChip de gustagua_ui)
                    // Usa getters del modelo que leen de reporte.mediciones
                    MedicionesChipRow(
                      ph: reporte.ph,
                      cloro: reporte.cloroLibre,
                      sal: reporte.salPpm?.toInt(),
                      temperatura: reporte.temperatura,
                    ),
                    const SizedBox(height: 4),
                  ],
                ),
                // Indicador de revisado (solo si no está pendiente)
                if (reporte.revisorId != null && !isPendingUpload)
                  Positioned(
                    bottom: 4,
                    right: 4,
                    child: Icon(
                      Icons.verified,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  bool _isHighContrastTheme(ThemeData theme) {
    return (theme.brightness == Brightness.light &&
            theme.primaryColor == Colors.black) ||
        (theme.brightness == Brightness.dark &&
            theme.primaryColor == Colors.white);
  }
}

/// Badge animado que indica que el reporte está pendiente de subir.
class PendingUploadBadge extends StatefulWidget {
  const PendingUploadBadge({super.key});

  @override
  State<PendingUploadBadge> createState() => PendingUploadBadgeState();
}

class PendingUploadBadgeState extends State<PendingUploadBadge>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);
    _animation = Tween<double>(
      begin: 0.4,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Opacity(
          opacity: _animation.value,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.tertiary.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: theme.colorScheme.tertiary.withValues(alpha: 0.5),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.cloud_upload_outlined,
                  size: 14,
                  color: theme.colorScheme.tertiary,
                ),
                const SizedBox(width: 4),
                Text(
                  'Subiendo',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.tertiary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// «Ver envío» con una flecha: la pista de que la tarjeta se puede tocar y de
/// qué abre. Va en el color de acción (no el gris de «deshabilitado»).
class ViewSyncHint extends StatelessWidget {
  const ViewSyncHint({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: color,
      fontWeight: FontWeight.w600,
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Flexible(
          child: Text(kReportCardViewSyncLabel, style: style),
        ),
        const SizedBox(width: 4),
        Icon(Icons.arrow_forward, size: 18, color: color),
      ],
    );
  }
}
