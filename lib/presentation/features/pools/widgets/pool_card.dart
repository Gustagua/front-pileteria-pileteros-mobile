import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../sync/sync_overview.dart';
import '../../sync/widgets/sync_status_row.dart';
import '../viewmodels/pools_list_viewmodel.dart';

/// El aviso de una piscina con un borrador que falta terminar.
const String kPoolCardUnfinishedLabel = 'Falta terminar este reporte';

/// Tarjeta de una piscina en la lista de la cuenta: nombre, ubicación,
/// litros y el estado de su reporte del día.
class PoolCard extends StatelessWidget {
  const PoolCard({
    super.key,
    required this.piscina,
    required this.state,
    this.onTap,
    this.syncGroup,
    this.isHighlighted = false,
  });

  final Piscina piscina;

  /// Estado del reporte de la piscina (sin empezar, en curso, completado).
  final PiscinaReportState state;

  final VoidCallback? onTap;

  /// El reporte de hoy en la cola de envío, si todavía no terminó de llegar: su
  /// estado real va debajo del nombre.
  final SyncGroup? syncGroup;

  /// Al salir con borradores, «Seguir con los reportes» marca las piscinas que
  /// falta terminar: borde de color y el aviso «Falta terminar», para que no
  /// dependa solo del color.
  final bool isHighlighted;

  /// El reporte de la piscina está completo pero su envío necesita atención:
  /// no se dice «Reporte completado» ni se muestra la insignia verde; el
  /// estado real va en la fila de envío (el mismo que en «Reportes»).
  bool get _completedButNeedsAttention =>
      state == PiscinaReportState.completed &&
      syncGroup?.status == SyncGroupStatus.needsAttention;

  @override
  Widget build(BuildContext context) {
    final card = _buildCard(context);
    if (!isHighlighted) return card;
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.md),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: _getStateColor(PiscinaReportState.inProgress, theme),
          width: 3,
        ),
      ),
      child: card,
    );
  }

  Widget _buildCard(BuildContext context) {
    final theme = Theme.of(context);

    return AdaptiveCard(
      margin: isHighlighted
          ? EdgeInsets.zero
          : const EdgeInsets.only(bottom: GustaguaSpacing.md),
      onTap: () => onTap?.call(),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Imagen placeholder de la piscina
              _buildPoolImage(context, theme, piscina),

              // Información de la piscina
              Padding(
                padding: const EdgeInsets.all(GustaguaSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.pool,
                          color: theme.colorScheme.primary,
                          size: 24,
                        ),
                        const SizedBox(width: GustaguaSpacing.sm),
                        Expanded(
                          child: Text(
                            piscina.nombre,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),

                    // Ubicación si existe
                    if (piscina.ubicacion?.isNotEmpty == true) ...[
                      const SizedBox(height: GustaguaSpacing.xs),
                      Row(
                        children: [
                          Icon(
                            Icons.location_on_outlined,
                            size: 16,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.6,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              piscina.ubicacion!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],

                    // Litros si existe
                    if (piscina.litros != null) ...[
                      const SizedBox(height: GustaguaSpacing.xs),
                      Row(
                        children: [
                          Icon(
                            Icons.water_drop_outlined,
                            size: 16,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.7,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${_formatLitros(piscina.litros!)} litros',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    if (syncGroup != null) ...[
                      const SizedBox(height: GustaguaSpacing.sm),
                      ReportSyncStatusRow(group: syncGroup!),
                    ],

                    if (isHighlighted) ...[
                      const SizedBox(height: GustaguaSpacing.sm),
                      Row(
                        children: [
                          Icon(
                            Icons.edit_note,
                            size: 20,
                            color: _getStateColor(
                              PiscinaReportState.inProgress,
                              theme,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              kPoolCardUnfinishedLabel,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    const SizedBox(height: GustaguaSpacing.sm),

                    // Botón de acción
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (!_completedButNeedsAttention) ...[
                          Flexible(
                            child: Text(
                              _getActionText(state),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Icon(
                          Icons.arrow_forward,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Icono de estado en esquina superior derecha
          if (state != PiscinaReportState.notStarted &&
              !_completedButNeedsAttention)
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _getStateColor(state, theme).withValues(alpha: 0.3),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.1),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Icon(
                  _getStateIcon(state),
                  size: 20,
                  color: _getStateColor(state, theme),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPoolImage(
    BuildContext context,
    ThemeData theme,
    Piscina piscina,
  ) {
    // Imagen placeholder consistente con HotelCard
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
      child: Container(
        height: 120,
        width: double.infinity,
        color: theme.colorScheme.surfaceContainerHighest,
        child: Icon(
          Icons.pool,
          size: 50,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  String _formatLitros(int litros) {
    if (litros >= 1000000) {
      return '${(litros / 1000000).toStringAsFixed(1)}M';
    } else if (litros >= 1000) {
      return '${(litros / 1000).toStringAsFixed(0)}K';
    }
    return litros.toString();
  }

  IconData _getStateIcon(PiscinaReportState state) {
    switch (state) {
      case PiscinaReportState.notStarted:
        return Icons.circle_outlined;
      case PiscinaReportState.inProgress:
        return Icons.edit_outlined;
      case PiscinaReportState.completed:
        return Icons.check_circle;
    }
  }

  Color _getStateColor(PiscinaReportState state, ThemeData theme) {
    switch (state) {
      case PiscinaReportState.notStarted:
        return theme.colorScheme.onSurface.withValues(alpha: 0.5);
      case PiscinaReportState.inProgress:
        return theme.brightness == Brightness.dark
            ? Colors.orange.shade300
            : Colors.orange.shade700;
      case PiscinaReportState.completed:
        return GustaguaColors.success;
    }
  }

  String _getActionText(PiscinaReportState state) {
    switch (state) {
      case PiscinaReportState.notStarted:
        return 'Crear reporte';
      case PiscinaReportState.inProgress:
        return 'Continuar reporte';
      case PiscinaReportState.completed:
        return 'Reporte completado';
    }
  }
}
