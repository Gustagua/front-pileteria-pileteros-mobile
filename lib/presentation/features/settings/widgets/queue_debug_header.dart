import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../../../domain/repositories/queue_repository.dart';
import 'queue_item_card.dart';

/// Cabecera con los contadores de la cola por estado.
class QueueStatsHeader extends StatelessWidget {
  const QueueStatsHeader({super.key, required this.stats});

  /// Cantidad de ítems por nombre de estado
  /// (`pending`, `uploading`, `failed`, `completed`).
  final Map<String, int> stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(GustaguaSpacing.md),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          QueueStatBadge(
            label: 'Pendientes',
            count: stats['pending'] ?? 0,
            color: Colors.orange,
          ),
          QueueStatBadge(
            label: 'Subiendo',
            count: stats['uploading'] ?? 0,
            color: GustaguaColors.primaryCyan,
          ),
          QueueStatBadge(
            label: 'Fallidos',
            count: stats['failed'] ?? 0,
            color: Colors.red,
          ),
          QueueStatBadge(
            label: 'Completados',
            count: stats['completed'] ?? 0,
            color: Colors.green,
          ),
        ],
      ),
    );
  }
}

/// Chips para filtrar la cola por estado.
class QueueFilterChips extends StatelessWidget {
  const QueueFilterChips({
    super.key,
    required this.selected,
    required this.hideCompleted,
    required this.onSelected,
  });

  /// Estado elegido; `null` muestra todos.
  final QueueItemStatus? selected;

  /// Si es `true`, no se ofrece el chip de completados.
  final bool hideCompleted;

  final ValueChanged<QueueItemStatus?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        horizontal: GustaguaSpacing.md,
        vertical: GustaguaSpacing.sm,
      ),
      child: Row(
        children: [
          FilterChip(
            label: const Text('Todos'),
            selected: selected == null,
            onSelected: (_) => onSelected(null),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Pendientes'),
            selected: selected == QueueItemStatus.pending,
            onSelected: (_) => onSelected(QueueItemStatus.pending),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Subiendo'),
            selected: selected == QueueItemStatus.uploading,
            onSelected: (_) => onSelected(QueueItemStatus.uploading),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Fallidos'),
            selected: selected == QueueItemStatus.failed,
            onSelected: (_) => onSelected(QueueItemStatus.failed),
          ),
          if (!hideCompleted) ...[
            const SizedBox(width: 8),
            FilterChip(
              label: const Text('Completados'),
              selected: selected == QueueItemStatus.completed,
              onSelected: (_) => onSelected(QueueItemStatus.completed),
            ),
          ],
        ],
      ),
    );
  }
}
