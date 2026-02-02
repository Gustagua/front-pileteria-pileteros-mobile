// lib/presentation/features/notifications/views/notifications_list_view.dart
//
// Vista de lista de notificaciones in-app.

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../domain/entities/notification.dart';
import '../viewmodels/notifications_viewmodel.dart';

/// Formatea una fecha de forma relativa ("hace 5 minutos", "ayer", etc.)
String _formatTimeAgo(DateTime dateTime) {
  final now = DateTime.now();
  final difference = now.difference(dateTime);

  if (difference.inSeconds < 60) {
    return 'hace un momento';
  } else if (difference.inMinutes < 60) {
    final minutes = difference.inMinutes;
    return minutes == 1 ? 'hace 1 minuto' : 'hace $minutes minutos';
  } else if (difference.inHours < 24) {
    final hours = difference.inHours;
    return hours == 1 ? 'hace 1 hora' : 'hace $hours horas';
  } else if (difference.inDays < 7) {
    final days = difference.inDays;
    if (days == 1) return 'ayer';
    return 'hace $days días';
  } else if (difference.inDays < 30) {
    final weeks = (difference.inDays / 7).floor();
    return weeks == 1 ? 'hace 1 semana' : 'hace $weeks semanas';
  } else if (difference.inDays < 365) {
    final months = (difference.inDays / 30).floor();
    return months == 1 ? 'hace 1 mes' : 'hace $months meses';
  } else {
    final years = (difference.inDays / 365).floor();
    return years == 1 ? 'hace 1 año' : 'hace $years años';
  }
}

/// Vista de lista de notificaciones.
///
/// Muestra todas las notificaciones del usuario con opciones para:
/// - Marcar como leída (tap)
/// - Marcar todas como leídas (botón en AppBar)
/// - Pull to refresh
/// - Scroll infinito (paginación)
class NotificationsListView extends StatefulWidget {
  const NotificationsListView({super.key});

  @override
  State<NotificationsListView> createState() => _NotificationsListViewState();
}

class _NotificationsListViewState extends State<NotificationsListView> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();

    // Inicializar ViewModel
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<NotificationsViewModel>().init();
    });

    // Scroll infinito
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      context.read<NotificationsViewModel>().loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notificaciones'),
        actions: [
          Consumer<NotificationsViewModel>(
            builder: (context, vm, _) {
              if (vm.unreadCount == 0) return const SizedBox.shrink();

              return TextButton.icon(
                onPressed: vm.markAllAsRead,
                icon: const Icon(Icons.done_all, size: 18),
                label: const Text('Marcar todas'),
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.primary,
                ),
              );
            },
          ),
        ],
      ),
      body: Consumer<NotificationsViewModel>(
        builder: (context, vm, _) {
          return switch (vm.loadState) {
            NotificationsLoadState.initial ||
            NotificationsLoadState.loading =>
              const Center(child: CircularProgressIndicator()),
            NotificationsLoadState.error => _ErrorView(
                message: vm.errorMessage ?? 'Error desconocido',
                onRetry: vm.loadNotifications,
              ),
            NotificationsLoadState.loaded ||
            NotificationsLoadState.loadingMore =>
              _NotificationsList(
                notifications: vm.notifications,
                isLoadingMore: vm.loadState == NotificationsLoadState.loadingMore,
                hasMore: vm.hasMore,
                scrollController: _scrollController,
                onRefresh: vm.refresh,
                onMarkAsRead: vm.markAsRead,
              ),
          };
        },
      ),
    );
  }
}

class _NotificationsList extends StatelessWidget {
  const _NotificationsList({
    required this.notifications,
    required this.isLoadingMore,
    required this.hasMore,
    required this.scrollController,
    required this.onRefresh,
    required this.onMarkAsRead,
  });

  final List<AppNotification> notifications;
  final bool isLoadingMore;
  final bool hasMore;
  final ScrollController scrollController;
  final Future<void> Function() onRefresh;
  final void Function(int) onMarkAsRead;

  @override
  Widget build(BuildContext context) {
    if (notifications.isEmpty) {
      return _EmptyView(onRefresh: onRefresh);
    }

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        controller: scrollController,
        padding: const EdgeInsets.symmetric(vertical: GustaguaSpacing.sm),
        itemCount: notifications.length + (isLoadingMore || hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= notifications.length) {
            return const Padding(
              padding: EdgeInsets.all(GustaguaSpacing.md),
              child: Center(child: CircularProgressIndicator()),
            );
          }

          final notification = notifications[index];
          return _NotificationTile(
            notification: notification,
            onTap: () => onMarkAsRead(notification.id),
          );
        },
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({
    required this.notification,
    required this.onTap,
  });

  final AppNotification notification;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isUnread = !notification.isRead;

    return Material(
      color: isUnread
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.1)
          : null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: GustaguaSpacing.md,
            vertical: GustaguaSpacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Indicador de no leída
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(top: 6, right: 12),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isUnread
                      ? _getPriorityColor(notification.priority)
                      : Colors.transparent,
                ),
              ),

              // Ícono de categoría
              _CategoryIcon(category: notification.category),

              const SizedBox(width: GustaguaSpacing.sm),

              // Contenido
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Título
                    Text(
                      notification.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: isUnread ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),

                    const SizedBox(height: 4),

                    // Body
                    Text(
                      notification.body,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),

                    const SizedBox(height: 4),

                    // Tiempo
                    Text(
                      _formatTimeAgo(notification.createdAt),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.7,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Indicador de prioridad alta
              if (notification.isHighPriority)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    Icons.priority_high,
                    size: 18,
                    color: _getPriorityColor(notification.priority),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Color _getPriorityColor(NotificationPriority priority) {
    return switch (priority) {
      NotificationPriority.critical => GustaguaColors.error,
      NotificationPriority.high => GustaguaColors.warning,
      NotificationPriority.normal => GustaguaColors.primaryCyan,
      NotificationPriority.low => GustaguaColors.info,
    };
  }
}

class _CategoryIcon extends StatelessWidget {
  const _CategoryIcon({this.category});

  final String? category;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (category) {
      'tareas' => (Icons.task_alt, GustaguaColors.warning),
      'reportes' => (Icons.description, GustaguaColors.success),
      'stock' => (Icons.inventory, GustaguaColors.primaryCyan),
      'system' => (Icons.settings, GustaguaColors.primaryDarkCyan),
      _ => (Icons.notifications, GustaguaColors.primaryCyan),
    };

    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, color: color, size: 20),
    );
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView({required this.onRefresh});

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

class _ErrorView extends StatelessWidget {
  const _ErrorView({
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
            Icon(
              Icons.error_outline,
              size: 64,
              color: theme.colorScheme.error,
            ),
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
