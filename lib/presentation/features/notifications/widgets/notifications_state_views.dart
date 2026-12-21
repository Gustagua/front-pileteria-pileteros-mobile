import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import '../../../../domain/entities/entities.dart';

class NotificationsEmptyView extends StatelessWidget {
  const NotificationsEmptyView({super.key, required this.onRefresh});

  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        children: [
          SizedBox(height: MediaQuery.of(context).size.height * 0.2),
          Icon(
            Icons.notifications_none,
            size: 80,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
          ),
          const SizedBox(height: GustaguaSpacing.md),
          Text(
            'No hay notificaciones',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: GustaguaSpacing.sm),
          Text(
            'Las notificaciones de tareas y reportes\naparecerán aquí',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class NotificationsErrorView extends StatelessWidget {
  const NotificationsErrorView({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 64, color: theme.colorScheme.error),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              message,
              style: theme.textTheme.bodyLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: GustaguaSpacing.md),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }
}

class NotificationsNoConnectionView extends StatelessWidget {
  const NotificationsNoConnectionView({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.wifi_off, size: 72, color: theme.colorScheme.error),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              'Esta funcionalidad requiere conexión a internet',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: GustaguaSpacing.md),
            ElevatedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Vista cuando no hay resultados para el filtro.
class NotificationsNoResultsView extends StatelessWidget {
  const NotificationsNoResultsView({
    super.key,
    required this.priorityFilter,
    required this.onClear,
  });

  final NotificationPriority priorityFilter;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final priorityName = switch (priorityFilter) {
      NotificationPriority.critical => 'críticas',
      NotificationPriority.high => 'de alta prioridad',
      NotificationPriority.normal => 'normales',
      NotificationPriority.low => 'de baja prioridad',
    };

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.filter_list_off,
            size: 48,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
          ),
          const SizedBox(height: GustaguaSpacing.md),
          Text(
            'No hay notificaciones $priorityName',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: GustaguaSpacing.sm),
          TextButton(onPressed: onClear, child: const Text('Mostrar todas')),
        ],
      ),
    );
  }
}
