// lib/presentation/widgets/notification_badge.dart
//
// Widget de badge para mostrar conteo de notificaciones no leídas.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../infra/notifications/notification_sync_service.dart';

/// Widget que muestra un ícono de campana con badge de conteo.
///
/// Se actualiza automáticamente cuando cambia el conteo de no leídas.
/// Usa AnimatedSwitcher para transiciones suaves.
class NotificationBadge extends StatefulWidget {
  const NotificationBadge({
    super.key,
    required this.syncService,
    required this.onTap,
    this.iconSize = 24.0,
  });

  /// Servicio de sincronización de notificaciones.
  final NotificationSyncService syncService;

  /// Callback cuando se toca el ícono.
  final VoidCallback onTap;

  /// Tamaño del ícono.
  final double iconSize;

  @override
  State<NotificationBadge> createState() => _NotificationBadgeState();
}

class _NotificationBadgeState extends State<NotificationBadge>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  StreamSubscription<int>? _countSubscription;
  int _unreadCount = 0;

  @override
  void initState() {
    super.initState();

    // Animación de pulso cuando llega una nueva notificación
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.3).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeOut),
    );

    // Valor inicial
    _unreadCount = widget.syncService.unreadCount;

    // Escuchar cambios
    _countSubscription = widget.syncService.unreadCountStream.listen((count) {
      if (count > _unreadCount) {
        // Nueva notificación: pulsar
        _pulseController.forward().then((_) => _pulseController.reverse());
      }
      if (mounted) {
        setState(() => _unreadCount = count);
      }
    });
  }

  @override
  void dispose() {
    _countSubscription?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: AnimatedBuilder(
        animation: _pulseAnimation,
        builder: (context, child) {
          return Transform.scale(
            scale: _unreadCount > 0 ? _pulseAnimation.value : 1.0,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  _unreadCount > 0
                      ? Icons.notifications_active
                      : Icons.notifications_outlined,
                  size: widget.iconSize,
                ),
                if (_unreadCount > 0)
                  Positioned(
                    right: -6,
                    top: -4,
                    child: _Badge(count: _unreadCount),
                  ),
              ],
            ),
          );
        },
      ),
      tooltip: _unreadCount > 0
          ? '$_unreadCount notificaciones sin leer'
          : 'Notificaciones',
      onPressed: widget.onTap,
    );
  }
}

/// Badge circular con el conteo.
class _Badge extends StatelessWidget {
  const _Badge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final displayText = count > 99 ? '99+' : count.toString();

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      transitionBuilder: (child, animation) {
        return ScaleTransition(scale: animation, child: child);
      },
      child: Container(
        key: ValueKey(displayText),
        constraints: const BoxConstraints(
          minWidth: 18,
          minHeight: 18,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: GustaguaColors.error,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: Theme.of(context).scaffoldBackgroundColor,
            width: 1.5,
          ),
        ),
        child: Text(
          displayText,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

/// Widget simplificado solo para mostrar el badge sin el ícono.
///
/// Útil para integrarlo con otros widgets.
class NotificationCountBadge extends StatelessWidget {
  const NotificationCountBadge({
    super.key,
    required this.count,
  });

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();

    return _Badge(count: count);
  }
}
