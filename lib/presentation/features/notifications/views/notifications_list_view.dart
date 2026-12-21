// lib/presentation/features/notifications/views/notifications_list_view.dart
//
// Vista de lista de notificaciones in-app.

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../domain/entities/entities.dart';
import '../../settings/settings.dart';
import '../viewmodels/notifications_viewmodel.dart';
import '../viewmodels/supervisor_visits_viewmodel.dart';
import '../widgets/active_visits_section.dart';
import '../widgets/notification_tile.dart';
import '../widgets/notifications_state_views.dart';
import '../widgets/notifications_filter_bar.dart';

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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notificaciones'),
        actions: [
          // Botón marcar todas como leídas
          Consumer<NotificationsViewModel>(
            builder: (context, vm, _) {
              if (vm.unreadCount == 0) return const SizedBox.shrink();

              return IconButton(
                onPressed: vm.markAllAsRead,
                icon: const Icon(Icons.done_all),
                tooltip: 'Marcar todas como leídas',
              );
            },
          ),
          // Menú de eliminar
          Consumer<NotificationsViewModel>(
            builder: (context, vm, _) {
              if (vm.notifications.isEmpty) return const SizedBox.shrink();

              return PopupMenuButton<String>(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Eliminar notificaciones',
                onSelected: (value) async {
                  switch (value) {
                    case 'read':
                      final readCount = vm.notifications.where((n) => n.isRead).length;
                      if (readCount == 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('No hay notificaciones leídas')),
                        );
                        return;
                      }
                      final confirmRead = await _showConfirmDialog(
                        context,
                        'Eliminar leídas',
                        '¿Eliminar las $readCount notificaciones leídas?',
                      );
                      if (confirmRead == true) {
                        await vm.deleteReadNotifications();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('$readCount notificaciones eliminadas')),
                          );
                        }
                      }
                    case 'all':
                      final confirmAll = await _showConfirmDialog(
                        context,
                        'Eliminar todas',
                        '¿Eliminar todas las ${vm.notifications.length} notificaciones?',
                      );
                      if (confirmAll == true) {
                        final count = vm.notifications.length;
                        await vm.deleteAllNotifications();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('$count notificaciones eliminadas')),
                          );
                        }
                      }
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'read',
                    child: Row(
                      children: [
                        Icon(Icons.mark_email_read_outlined, size: 20),
                        SizedBox(width: 12),
                        Text('Eliminar leídas'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'all',
                    child: Row(
                      children: [
                        Icon(Icons.delete_forever_outlined, size: 20),
                        SizedBox(width: 12),
                        Text('Eliminar todas'),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
          // Botón de configuración
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => SettingsView.navigateTo(context),
          ),
        ],
      ),
      body: _NotificationsViewContent(scrollController: _scrollController),
    );
  }

  Future<bool?> _showConfirmDialog(
    BuildContext context,
    String title,
    String message,
  ) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
  }
}

/// Contenido principal de la vista de notificaciones.
class _NotificationsViewContent extends StatefulWidget {
  const _NotificationsViewContent({required this.scrollController});

  final ScrollController scrollController;

  @override
  State<_NotificationsViewContent> createState() =>
      _NotificationsViewContentState();
}

class _NotificationsViewContentState extends State<_NotificationsViewContent> {
  NotificationPriority? _priorityFilter;

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationsViewModel>(
      builder: (context, vm, _) {
        return switch (vm.loadState) {
          NotificationsLoadState.initial ||
          NotificationsLoadState.loading =>
            const Center(child: CircularProgressIndicator()),
          NotificationsLoadState.noConnection => NotificationsNoConnectionView(
              onRetry: vm.loadNotifications,
            ),
          NotificationsLoadState.error => NotificationsErrorView(
              message: vm.errorMessage ?? 'Error desconocido',
              onRetry: vm.loadNotifications,
            ),
          NotificationsLoadState.loaded ||
          NotificationsLoadState.loadingMore =>
            _NotificationsList(
              notifications: vm.notifications,
              isLoadingMore: vm.loadState == NotificationsLoadState.loadingMore,
              hasMore: vm.hasMore,
              scrollController: widget.scrollController,
              onRefresh: vm.refresh,
              onMarkAsRead: vm.markAsRead,
              onDelete: vm.deleteNotification,
              priorityFilter: _priorityFilter,
              onPriorityFilterChanged: (priority) {
                setState(() => _priorityFilter = priority);
              },
            ),
        };
      },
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
    required this.onDelete,
    required this.priorityFilter,
    required this.onPriorityFilterChanged,
  });

  final List<AppNotification> notifications;
  final bool isLoadingMore;
  final bool hasMore;
  final ScrollController scrollController;
  final Future<void> Function() onRefresh;
  final void Function(int) onMarkAsRead;
  final void Function(int) onDelete;
  final NotificationPriority? priorityFilter;
  final void Function(NotificationPriority?) onPriorityFilterChanged;

  @override
  Widget build(BuildContext context) {
    // Filtrar notificaciones según prioridad seleccionada
    final filtered = priorityFilter == null
        ? notifications
        : notifications.where((n) => n.priority == priorityFilter).toList();

    if (notifications.isEmpty) {
      return NotificationsEmptyView(onRefresh: onRefresh);
    }

    return Column(
      children: [
        // Sección de visitas activas (solo supervisores)
        // Se oculta automáticamente si no hay visitas o no hay provider
        if (context.watch<SupervisorVisitsViewModel?>() != null)
          const ActiveVisitsSection(),

        // Barra de filtros
        NotificationsFilterBar(
          selected: priorityFilter,
          onChanged: onPriorityFilterChanged,
          totalCount: notifications.length,
          filteredCount: filtered.length,
        ),

        // Lista
        Expanded(
          child: filtered.isEmpty
              ? NotificationsNoResultsView(
                  priorityFilter: priorityFilter!,
                  onClear: () => onPriorityFilterChanged(null),
                )
              : RefreshIndicator(
                  onRefresh: onRefresh,
                  child: ListView.builder(
                    controller: scrollController,
                    padding:
                        const EdgeInsets.symmetric(vertical: GustaguaSpacing.sm),
                    itemCount:
                        filtered.length + (isLoadingMore || hasMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= filtered.length) {
                        return const Padding(
                          padding: EdgeInsets.all(GustaguaSpacing.md),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }

                      final notification = filtered[index];
                      return NotificationTile(
                        notification: notification,
                        onTap: () => onMarkAsRead(notification.id),
                        onDelete: () => onDelete(notification.id),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
