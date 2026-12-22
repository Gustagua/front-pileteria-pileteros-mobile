import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../sync/sync_texts.dart';

/// Card de hotel (similar a legacy).
class HotelCard extends StatelessWidget {
  const HotelCard({
    super.key,
    required this.cuenta,
    required this.piscinasCount,
    required this.onTap,
    this.inProgressCount = 0,
    this.completedCount = 0,
    this.needsAttentionCount = 0,
    this.hasActiveSession = false,
  });

  final Cuenta cuenta;
  final int piscinasCount;
  final int inProgressCount;
  final int completedCount;

  /// Piscinas del hotel cuyo reporte de hoy tiene el envío en «Necesita
  /// atención». Con alguna, en lugar del tilde de «todo completado» va ese
  /// mismo estado, igual que en la lista de piscinas (mobile#125).
  final int needsAttentionCount;
  final bool hasActiveSession;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AdaptiveCard(
      margin: const EdgeInsets.only(bottom: 16.0),
      onTap: onTap,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Imagen placeholder del hotel
              ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(12),
                ),
                child: Container(
                  height: 120,
                  width: double.infinity,
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: Icon(
                    Icons.hotel,
                    size: 50,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),

              // Información del hotel
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.hotel, color: theme.colorScheme.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            cuenta.nombre,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),

                    // Dirección si existe
                    if (cuenta.direccion != null) ...[
                      const SizedBox(height: 4),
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
                              cuenta.direccion!,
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

                    const SizedBox(height: 8),

                    // Contador de piscinas
                    Row(
                      children: [
                        Icon(
                          Icons.pool,
                          size: 16,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.7,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$piscinasCount piscina${piscinasCount != 1 ? 's' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.7,
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    // Botón de acción
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          'Ver piscinas',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 4),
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

          // Badge de estado en esquina superior derecha
          if (inProgressCount > 0 || completedCount > 0 || hasActiveSession)
            // Con `left` y `right` la insignia tiene el ancho de la tarjeta como
            // tope: con texto grande «Necesita atención» baja de renglón en vez
            // de salirse.
            Positioned(
              top: 8,
              left: 8,
              right: 8,
              child: Align(
                alignment: Alignment.topRight,
                child: _buildStatusBadge(context, theme),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(BuildContext context, ThemeData theme) {
    // Si hay en progreso o sesión activa, mostrar lápiz amarillo
    if (inProgressCount > 0 || hasActiveSession) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: GustaguaColors.warning.withValues(alpha: 0.5),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.edit, size: 14, color: GustaguaColors.warning),
            if (inProgressCount > 0) ...[
              const SizedBox(width: 4),
              Text(
                '$inProgressCount',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: GustaguaColors.warning,
                ),
              ),
            ],
          ],
        ),
      );
    }

    // Todos cargados, pero un envío necesita atención: no hay tilde, va el
    // mismo estado que muestra la piscina.
    if (completedCount == piscinasCount &&
        completedCount > 0 &&
        needsAttentionCount > 0) {
      return _buildNeedsAttentionBadge(theme);
    }

    // Si todos completados, mostrar tilde verde
    if (completedCount == piscinasCount && completedCount > 0) {
      return Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          shape: BoxShape.circle,
          border: Border.all(
            color: GustaguaColors.success.withValues(alpha: 0.5),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: const Icon(Icons.check, size: 16, color: GustaguaColors.success),
      );
    }

    // Si algunos completados, mostrar progreso
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: GustaguaColors.success.withValues(alpha: 0.5),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.check_circle_outline,
            size: 14,
            color: GustaguaColors.success,
          ),
          const SizedBox(width: 4),
          Text(
            '$completedCount/$piscinasCount',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: GustaguaColors.success,
            ),
          ),
        ],
      ),
    );
  }

  /// «Necesita atención» con su ícono y en negrita, en el color de error: el
  /// estado no depende solo del color.
  Widget _buildNeedsAttentionBadge(ThemeData theme) {
    final color = theme.colorScheme.error;
    return Semantics(
      container: true,
      label: 'Estado del envío: $kSyncStatusNeedsAttention',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.5)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 14, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                kSyncStatusNeedsAttention,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
