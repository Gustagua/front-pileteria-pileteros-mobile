// lib/presentation/widgets/upload_status_banner.dart
//
// Banner fijable que muestra el estado de subida de reportes.
// Se actualiza automáticamente con el estado de la cola.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../domain/repositories/queue_repository.dart';
import '../../infra/notifications/notification_service.dart';

/// Estado de la subida de reportes para mostrar en el banner.
class UploadStatus {
  const UploadStatus({
    this.pending = 0,
    this.uploading = 0,
    this.failed = 0,
    this.completed = 0,
    this.isProcessing = false,
  });

  final int pending;
  final int uploading;
  final int failed;
  final int completed;
  final bool isProcessing;

  /// Total de items pendientes o con error.
  int get totalPending => pending + failed;

  /// Si hay algo en cola.
  bool get hasItems => pending > 0 || uploading > 0 || failed > 0;

  /// Si todo está subido.
  bool get allCompleted => pending == 0 && uploading == 0 && failed == 0;
}

/// Banner que muestra el estado de subida de reportes.
///
/// Diseño:
/// - Oculto cuando no hay nada en cola
/// - Azul cuando está subiendo
/// - Verde cuando todo está subido (desaparece después de unos segundos)
/// - Rojo/naranja cuando hay errores
///
/// Ejemplo de uso:
/// ```dart
/// UploadStatusBanner(
///   queueRepository: sl.queueRepository,
///   onTap: () => Navigator.push(context, QueueDetailsRoute()),
/// )
/// ```
class UploadStatusBanner extends StatefulWidget {
  const UploadStatusBanner({
    super.key,
    required this.queueRepository,
    this.onTap,
    this.refreshInterval = const Duration(seconds: 5),
    this.showCompletedDuration = const Duration(seconds: 3),
  });

  final QueueRepository queueRepository;
  final VoidCallback? onTap;
  final Duration refreshInterval;
  final Duration showCompletedDuration;

  @override
  State<UploadStatusBanner> createState() => _UploadStatusBannerState();
}

class _UploadStatusBannerState extends State<UploadStatusBanner>
    with SingleTickerProviderStateMixin {
  UploadStatus _status = const UploadStatus();
  Timer? _refreshTimer;
  Timer? _hideCompletedTimer;
  bool _showCompleted = false;
  bool _wasProcessing = false;

  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOut,
    );

    _loadStatus();
    _startRefreshTimer();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _hideCompletedTimer?.cancel();
    _animationController.dispose();
    super.dispose();
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(widget.refreshInterval, (_) {
      _loadStatus();
    });
  }

  Future<void> _loadStatus() async {
    final result = await widget.queueRepository.getQueueStats();

    if (!mounted) return;

    result.when(
      success: (stats) {
        final newStatus = UploadStatus(
          pending: stats[QueueItemStatus.pending] ?? 0,
          uploading: stats[QueueItemStatus.uploading] ?? 0,
          failed: stats[QueueItemStatus.failed] ?? 0,
          completed: stats[QueueItemStatus.completed] ?? 0,
          isProcessing: (stats[QueueItemStatus.uploading] ?? 0) > 0,
        );

        // Detectar cuando terminó de procesar
        if (_wasProcessing && !newStatus.isProcessing && newStatus.allCompleted) {
          _showCompletedMessage();
          // Notificación de éxito
          NotificationService.instance.showUploadSuccess(count: _status.uploading);
        }
        _wasProcessing = newStatus.isProcessing;

        // Actualizar notificación del sistema
        _updateSystemNotification(newStatus);

        setState(() => _status = newStatus);

        // Mostrar/ocultar con animación
        if (_status.hasItems || _showCompleted) {
          _animationController.forward();
        } else {
          _animationController.reverse();
        }
      },
      failure: (_) {
        // Ignorar errores silenciosamente
      },
    );
  }
  
  /// Actualiza la notificación del sistema con el estado actual de la cola.
  void _updateSystemNotification(UploadStatus status) {
    if (status.hasItems) {
      NotificationService.instance.showQueueProgress(
        pending: status.pending,
        uploading: status.uploading,
        failed: status.failed,
      );
    } else {
      NotificationService.instance.cancelQueueNotification();
    }
  }

  void _showCompletedMessage() {
    setState(() => _showCompleted = true);
    _animationController.forward();

    _hideCompletedTimer?.cancel();
    _hideCompletedTimer = Timer(widget.showCompletedDuration, () {
      if (mounted) {
        setState(() => _showCompleted = false);
        if (!_status.hasItems) {
          _animationController.reverse();
        }
      }
    });
  }

  /// Fuerza una recarga del estado.
  void refresh() => _loadStatus();

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fadeAnimation,
      child: SizeTransition(
        sizeFactor: _fadeAnimation,
        axisAlignment: -1,
        child: _buildBanner(context),
      ),
    );
  }

  Widget _buildBanner(BuildContext context) {
    final theme = Theme.of(context);

    // Determinar colores y texto según estado
    Color backgroundColor;
    Color textColor;
    IconData icon;
    String message;

    if (_showCompleted && _status.allCompleted) {
      // Todo subido
      backgroundColor = GustaguaColors.success;
      textColor = Colors.white;
      icon = Icons.check_circle;
      message = '¡Reportes enviados correctamente!';
    } else if (_status.failed > 0) {
      // Hay errores
      backgroundColor = GustaguaColors.warning;
      textColor = Colors.white;
      icon = Icons.error_outline;
      message = _status.failed == 1
          ? '1 reporte con error - Tocá para reintentar'
          : '${_status.failed} reportes con error - Tocá para reintentar';
    } else if (_status.uploading > 0) {
      // Subiendo
      backgroundColor = GustaguaColors.primaryCyan;
      textColor = Colors.white;
      icon = Icons.cloud_upload;
      message = _status.uploading == 1
          ? 'Subiendo reporte...'
          : 'Subiendo ${_status.uploading} reportes...';
    } else if (_status.pending > 0) {
      // Pendientes
      backgroundColor = theme.colorScheme.surfaceContainerHighest;
      textColor = theme.colorScheme.onSurface;
      icon = Icons.schedule;
      message = _status.pending == 1
          ? '1 reporte pendiente de envío'
          : '${_status.pending} reportes pendientes de envío';
    } else {
      // Nada que mostrar
      return const SizedBox.shrink();
    }

    return Material(
      color: backgroundColor,
      child: InkWell(
        onTap: widget.onTap,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: GustaguaSpacing.md,
              vertical: GustaguaSpacing.sm,
            ),
            child: Row(
              children: [
                if (_status.isProcessing)
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(textColor),
                    ),
                  )
                else
                  Icon(icon, color: textColor, size: 20),
                const SizedBox(width: GustaguaSpacing.sm),
                Expanded(
                  child: Text(
                    message,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (widget.onTap != null && _status.failed > 0)
                  Icon(Icons.chevron_right, color: textColor, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
