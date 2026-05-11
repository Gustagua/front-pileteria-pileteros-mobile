import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../viewmodels/supervisor_visits_viewmodel.dart';
import 'active_visit_card.dart';

/// Sección de visitas activas para supervisores.
///
/// Se inserta arriba de la lista de notificaciones. Muestra las visitas
/// activas del día con cuadraditos de progreso, y debajo las completadas
/// recientemente (< 2h).
class ActiveVisitsSection extends StatelessWidget {
  const ActiveVisitsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<SupervisorVisitsViewModel?>();
    if (vm == null) return const SizedBox.shrink();

    final active = vm.activeVisits;
    final completed = vm.recentlyCompleted;

    if (active.isEmpty && completed.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (active.isNotEmpty) ...[
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              'Visitas activas',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          ...active.map(
            (visit) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ActiveVisitCard(visit: visit),
            ),
          ),
        ],
        if (completed.isNotEmpty) ...[
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              'Completadas hoy',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.6),
                  ),
            ),
          ),
          ...completed.map(
            (visit) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ActiveVisitCard(visit: visit),
            ),
          ),
        ],
        const Divider(height: 24),
      ],
    );
  }
}
