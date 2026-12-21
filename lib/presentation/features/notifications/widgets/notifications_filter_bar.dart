import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import '../../../../domain/entities/entities.dart';

/// Barra de filtros por prioridad.
class NotificationsFilterBar extends StatelessWidget {
  const NotificationsFilterBar({
    super.key,
    required this.selected,
    required this.onChanged,
    required this.totalCount,
    required this.filteredCount,
  });

  final NotificationPriority? selected;
  final void Function(NotificationPriority?) onChanged;
  final int totalCount;
  final int filteredCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: GustaguaSpacing.md,
        vertical: GustaguaSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant,
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          // Chips de filtro
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  NotificationsFilterChip(
                    label: 'Todas',
                    isSelected: selected == null,
                    onTap: () => onChanged(null),
                  ),
                  const SizedBox(width: 8),
                  NotificationsFilterChip(
                    label: 'Críticas',
                    color: GustaguaColors.error,
                    isSelected: selected == NotificationPriority.critical,
                    onTap: () => onChanged(NotificationPriority.critical),
                  ),
                  const SizedBox(width: 8),
                  NotificationsFilterChip(
                    label: 'Altas',
                    color: GustaguaColors.warning,
                    isSelected: selected == NotificationPriority.high,
                    onTap: () => onChanged(NotificationPriority.high),
                  ),
                  const SizedBox(width: 8),
                  NotificationsFilterChip(
                    label: 'Normales',
                    color: GustaguaColors.primaryCyan,
                    isSelected: selected == NotificationPriority.normal,
                    onTap: () => onChanged(NotificationPriority.normal),
                  ),
                ],
              ),
            ),
          ),

          // Contador
          if (selected != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                '$filteredCount/$totalCount',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class NotificationsFilterChip extends StatelessWidget {
  const NotificationsFilterChip({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.color,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chipColor = color ?? theme.colorScheme.primary;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? chipColor.withValues(alpha: 0.15) : null,
          border: Border.all(
            color: isSelected ? chipColor : theme.colorScheme.outline,
            width: isSelected ? 1.5 : 1,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: isSelected ? chipColor : theme.colorScheme.onSurfaceVariant,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
