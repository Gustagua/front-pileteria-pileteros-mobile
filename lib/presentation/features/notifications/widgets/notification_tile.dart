import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import '../../../../domain/entities/entities.dart';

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

class NotificationTile extends StatefulWidget {
  const NotificationTile({
    super.key,
    required this.notification,
    required this.onTap,
    required this.onDelete,
  });

  final AppNotification notification;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  State<NotificationTile> createState() => NotificationTileState();
}

class NotificationTileState extends State<NotificationTile> {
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
                content: const Text(
                  '¿Seguro que deseas eliminar esta notificación?',
                ),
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
            ) ??
            false;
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
                              NotificationCategoryIcon(
                                category: notification.category,
                              ),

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
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        secondChild: Text(
                                          notification.body,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                        crossFadeState: _isExpanded
                                            ? CrossFadeState.showSecond
                                            : CrossFadeState.showFirst,
                                        duration: const Duration(
                                          milliseconds: 200,
                                        ),
                                      ),
                                    ] else ...[
                                      Text(
                                        notification.body,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                    ],

                                    const SizedBox(height: 4),

                                    // Tiempo y categoría
                                    Row(
                                      children: [
                                        Text(
                                          _formatTimeAgo(
                                            notification.createdAt,
                                          ),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant
                                                    .withValues(alpha: 0.7),
                                              ),
                                        ),
                                        if (notification.category != null) ...[
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: theme
                                                  .colorScheme
                                                  .surfaceContainerHighest,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              notification.category!,
                                              style: theme.textTheme.labelSmall,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),

                                    // Botón "Más información" (expandido + action_url)
                                    if (_isExpanded &&
                                        notification.actionUrl != null) ...[
                                      const SizedBox(
                                        height: GustaguaSpacing.sm,
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          // TODO: Navegar a action_url
                                        },
                                        icon: const Icon(
                                          Icons.open_in_new,
                                          size: 16,
                                        ),
                                        label: const Text('Más información'),
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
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
                                      color: theme.colorScheme.onSurfaceVariant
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
                                        notification.priority,
                                      ).withValues(alpha: 0.7),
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

class NotificationCategoryIcon extends StatelessWidget {
  const NotificationCategoryIcon({super.key, this.category});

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
