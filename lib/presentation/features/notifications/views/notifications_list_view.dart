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
          NotificationsLoadState.noConnection => _NoConnectionView(
              onRetry: vm.loadNotifications,
            ),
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
      return _EmptyView(onRefresh: onRefresh);
    }

    return Column(
      children: [
        // Sección de visitas activas (solo supervisores)
        // Se oculta automáticamente si no hay visitas o no hay provider
        if (context.watch<SupervisorVisitsViewModel?>() != null)
          const ActiveVisitsSection(),

        // Barra de filtros
        _FilterBar(
          selected: priorityFilter,
          onChanged: onPriorityFilterChanged,
          totalCount: notifications.length,
          filteredCount: filtered.length,
        ),

        // Lista
        Expanded(
          child: filtered.isEmpty
              ? _NoResultsView(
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
                      return _NotificationTile(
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

/// Barra de filtros por prioridad.
class _FilterBar extends StatelessWidget {
  const _FilterBar({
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
                  _FilterChip(
                    label: 'Todas',
                    isSelected: selected == null,
                    onTap: () => onChanged(null),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    label: 'Críticas',
                    color: GustaguaColors.error,
                    isSelected: selected == NotificationPriority.critical,
                    onTap: () => onChanged(NotificationPriority.critical),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    label: 'Altas',
                    color: GustaguaColors.warning,
                    isSelected: selected == NotificationPriority.high,
                    onTap: () => onChanged(NotificationPriority.high),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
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

class _FilterChip extends StatelessWidget {
  const _FilterChip({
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

/// Vista cuando no hay resultados para el filtro.
class _NoResultsView extends StatelessWidget {
  const _NoResultsView({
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
          TextButton(
            onPressed: onClear,
            child: const Text('Mostrar todas'),
          ),
        ],
      ),
    );
  }
}

class _NotificationTile extends StatefulWidget {
  const _NotificationTile({
    required this.notification,
    required this.onTap,
    required this.onDelete,
  });

  final AppNotification notification;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  State<_NotificationTile> createState() => _NotificationTileState();
}

class _NotificationTileState extends State<_NotificationTile> {
  bool _isExpanded = false;
  bool _needsExpansion = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notification = widget.notification;
    final isUnread = !notification.isRead;
    
    // Determinar si el body necesita expansión (más de ~80 caracteres aprox 2 líneas)
    _needsExpansion = notification.body.length > 80;

    return Dismissible(
      key: ValueKey(notification.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: GustaguaSpacing.md),
        color: GustaguaColors.error,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(
              'Eliminar',
              style: theme.textTheme.labelLarge?.copyWith(color: Colors.white),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.delete, color: Colors.white),
          ],
        ),
      ),
      confirmDismiss: (_) async {
        // Mostrar confirmación
        return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Eliminar notificación'),
            content: const Text('¿Seguro que deseas eliminar esta notificación?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                style: TextButton.styleFrom(
                  foregroundColor: GustaguaColors.error,
                ),
                child: const Text('Eliminar'),
              ),
            ],
          ),
        ) ?? false;
      },
      onDismissed: (_) => widget.onDelete(),
      child: Material(
        color: isUnread
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.1)
            : null,
        child: InkWell(
          onTap: () {
            // Marcar como leída si no lo está
            if (isUnread) {
              widget.onTap();
            }
            // Toggle expandido solo si es necesario
            if (_needsExpansion) {
              setState(() => _isExpanded = !_isExpanded);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Barra de color de prioridad (siempre visible)
                  Container(
                    width: 4,
                    decoration: BoxDecoration(
                      color: _getPriorityColor(notification.priority),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(4),
                        bottomLeft: Radius.circular(4),
                      ),
                    ),
                  ),

                  // Contenido principal
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: GustaguaSpacing.md,
                        vertical: GustaguaSpacing.sm,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Fila principal: icono categoría + contenido
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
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
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                        fontWeight: isUnread
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),

                                    const SizedBox(height: 4),

                                    // Body
                                    if (_needsExpansion) ...[
                                      AnimatedCrossFade(
                                        firstChild: Text(
                                          notification.body,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                            color: theme.colorScheme
                                                .onSurfaceVariant,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        secondChild: Text(
                                          notification.body,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                            color: theme.colorScheme
                                                .onSurfaceVariant,
                                          ),
                                        ),
                                        crossFadeState: _isExpanded
                                            ? CrossFadeState.showSecond
                                            : CrossFadeState.showFirst,
                                        duration:
                                            const Duration(milliseconds: 200),
                                      ),
                                    ] else ...[
                                      Text(
                                        notification.body,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                          color: theme
                                              .colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],

                                    const SizedBox(height: 4),

                                    // Tiempo y categoría
                                    Row(
                                      children: [
                                        Text(
                                          _formatTimeAgo(
                                              notification.createdAt),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: theme.colorScheme
                                                .onSurfaceVariant
                                                .withValues(alpha: 0.7),
                                          ),
                                        ),
                                        if (notification.category !=
                                            null) ...[
                                          const SizedBox(width: 8),
                                          Container(
                                            padding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: theme.colorScheme
                                                  .surfaceContainerHighest,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              notification.category!,
                                              style:
                                                  theme.textTheme.labelSmall,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),

                                    // Botón "Más información" (expandido + action_url)
                                    if (_isExpanded &&
                                        notification.actionUrl != null) ...[
                                      const SizedBox(
                                          height: GustaguaSpacing.sm),
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          // TODO: Navegar a action_url
                                        },
                                        icon: const Icon(Icons.open_in_new,
                                            size: 16),
                                        label:
                                            const Text('Más información'),
                                        style: OutlinedButton.styleFrom(
                                          visualDensity:
                                              VisualDensity.compact,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),

                              // Columna derecha: expand/collapse + indicador leído
                              Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  // Indicador de expandir/contraer
                                  if (_needsExpansion)
                                    Icon(
                                      _isExpanded
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                      size: 20,
                                      color: theme
                                          .colorScheme.onSurfaceVariant
                                          .withValues(alpha: 0.5),
                                    )
                                  else
                                    const SizedBox(width: 20),

                                  const SizedBox(height: 4),

                                  // Doble tilde (leído)
                                  if (!isUnread)
                                    Icon(
                                      Icons.done_all,
                                      size: 16,
                                      color: _getPriorityColor(
                                              notification.priority)
                                          .withValues(alpha: 0.7),
                                    )
                                  else
                                    const SizedBox(height: 16),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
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
      'visitas' => (Icons.login_rounded, GustaguaColors.primaryCyan),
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

class _NoConnectionView extends StatelessWidget {
  const _NoConnectionView({required this.onRetry});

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
              Icons.wifi_off,
              size: 72,
              color: theme.colorScheme.error,
            ),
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
