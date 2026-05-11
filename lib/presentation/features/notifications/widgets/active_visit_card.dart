import 'package:flutter/material.dart';

import '../../../../infra/notifications/active_visits_tracker.dart';

/// Colores para los estados de piletas (idéntico a GPG web PiscinaEstado).
Color _poolColor(String estado) {
  switch (estado) {
    case 'verde':
      return Colors.green;
    case 'amarillo':
      return Colors.amber;
    case 'rojo':
      return Colors.red;
    case 'celeste':
      return Colors.lightBlue;
    default:
      return Colors.grey;
  }
}

/// Card de visita activa para el dashboard de supervisores.
///
/// Replica el estilo visual de los cuadraditos de colores de GPG web
/// (`hotel_card.dart:164-206`) adaptado al móvil.
class ActiveVisitCard extends StatelessWidget {
  const ActiveVisitCard({
    super.key,
    required this.visit,
    this.onTap,
  });

  final ActiveVisitState visit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isActive = visit.isActiva;

    return Card(
      elevation: isActive ? 2 : 0,
      color: isActive
          ? theme.colorScheme.surface
          : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header: hotel + piletero + hora
              _buildHeader(theme),
              const SizedBox(height: 8),
              // Cuadraditos de piletas
              if (visit.pools.isNotEmpty) ...[
                _buildPoolIndicators(theme),
                const SizedBox(height: 6),
              ],
              // Footer: estado o duración
              _buildFooter(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    return Row(
      children: [
        // Hotel name
        Expanded(
          child: Text(
            visit.cuentaNombre,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        // Piletero name
        Text(
          visit.pileteroNombre.split(' ').first +
              (visit.pileteroNombre.split(' ').length > 1
                  ? ' ${visit.pileteroNombre.split(' ').last[0]}.'
                  : ''),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(width: 8),
        // Hora entrada
        Text(
          visit.horaEntrada,
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  /// Cuadraditos 12x12 por pileta (idéntico a hotel_card.dart:164-206 de GPG web).
  Widget _buildPoolIndicators(ThemeData theme) {
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: visit.pools.take(8).map((pool) {
              return Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: _poolColor(pool.estado),
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }).toList(),
          ),
        ),
        if (visit.pools.length > 8)
          Text(
            '+${visit.pools.length - 8}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
        const SizedBox(width: 8),
        // Conteo
        Text(
          '${visit.completedCount}/${visit.pools.length} piletas',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter(ThemeData theme) {
    if (visit.isActiva) {
      return Row(
        children: [
          Icon(
            Icons.circle,
            size: 8,
            color: Colors.green.shade400,
          ),
          const SizedBox(width: 6),
          Text(
            'En curso...',
            style: theme.textTheme.bodySmall?.copyWith(
              color: Colors.green.shade600,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      );
    }

    // Completada
    return Text(
      '${visit.horaEntrada} → ${visit.horaSalida} · ${visit.duracionFormateada}',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
      ),
    );
  }
}
