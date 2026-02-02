// lib/presentation/widgets/upload_status_banner.dart
//
// Banner con barra de progreso que muestra el estado de subida de reportes.
// Diseño: barra de carga visual con contador n/m e indicador de errores permanentes.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../domain/repositories/queue_repository.dart';
import '../../infra/notifications/worker_notification_service.dart';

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

  /// Total de items en cola (pendientes + subiendo).
  int get totalInQueue => pending + uploading;
  
  /// Total de items que necesitan acción (pendientes + subiendo + fallidos).
  int get totalActive => pending + uploading + failed;

  /// Si hay algo en cola (excluyendo completados).
  bool get hasItems => pending > 0 || uploading > 0 || failed > 0;

  /// Si todo está subido y no hay errores.
  bool get allCompleted => pending == 0 && uploading == 0 && failed == 0;
  
  /// Progreso como fracción (0.0 - 1.0).
  double get progress {
    final total = completed + totalActive;
    if (total == 0) return 0.0;
    return completed / total;
  }
}

/// Banner con barra de progreso para estado de subida de reportes.
///
/// Diseño:
/// - Barra de progreso visual con n/m reportes
/// - Indicador de error permanente (ícono warning) si hay fallidos
/// - "Sin reportes por subir" cuando termina
/// - Colores: cyan subiendo, verde completado, warning con errores
class UploadStatusBanner extends StatefulWidget {
  const UploadStatusBanner({
    super.key,
    required this.queueRepository,
    this.onTap,
    this.refreshInterval = const Duration(seconds: 3),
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
  int _totalWhenStarted = 0; // Para calcular progreso real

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

        // Trackear el total cuando empieza a subir para mostrar progreso correcto
        if (!_wasProcessing && newStatus.isProcessing) {
          _totalWhenStarted = newStatus.totalActive + newStatus.completed;
        }

        // Detectar cuando terminó de procesar todo
        if (_wasProcessing && !newStatus.isProcessing && newStatus.allCompleted) {
          _showCompletedMessage();
          // Usar servicio unificado - él muestra la notificación de éxito
          WorkerNotificationService.showResult(
            successCount: _status.uploading,
          );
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

  void _updateSystemNotification(UploadStatus status) {
    // Solo actualizar notificación cuando hay items y NO está procesando
    // (cuando procesa, el worker maneja las notificaciones)
    if (status.hasItems && !status.isProcessing) {
      WorkerNotificationService.showProgress(
        state: status.failed > 0 
            ? QueueNotificationState.waitingConnection
            : QueueNotificationState.waitingConnection,
        pendingCount: status.pending,
        failedCount: status.failed,
        total: status.totalActive,
      );
    } else if (!status.hasItems) {
      WorkerNotificationService.cancelProgress();
    }
    // Cuando está procesando (uploading > 0), el worker gestiona las notificaciones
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

    // Estado: completado (temporal)
    if (_showCompleted && _status.allCompleted) {
      return _SuccessBanner(onTap: widget.onTap);
    }

    // Estado: sin reportes
    if (!_status.hasItems) {
      return const SizedBox.shrink();
    }

    // Calcular progreso
    final total = _totalWhenStarted > 0 ? _totalWhenStarted : _status.totalActive + _status.completed;
    final uploaded = _status.completed;
    final remaining = _status.totalActive;
    final progress = total > 0 ? uploaded / total : 0.0;

    // Determinar estado visual
    final hasErrors = _status.failed > 0;
    final isUploading = _status.uploading > 0;

    return Material(
      color: hasErrors 
          ? GustaguaColors.warning.withValues(alpha: 0.15)
          : isUploading
              ? GustaguaColors.primaryCyan.withValues(alpha: 0.1)
              : theme.colorScheme.surfaceContainerHighest,
      child: InkWell(
        onTap: widget.onTap,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: GustaguaSpacing.md,
              vertical: GustaguaSpacing.sm,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Fila superior: ícono + texto + contador
                Row(
                  children: [
                    // Ícono de estado
                    _buildStatusIcon(theme, hasErrors, isUploading),
                    const SizedBox(width: GustaguaSpacing.sm),
                    
                    // Texto de estado
                    Expanded(
                      child: _buildStatusText(theme, hasErrors, isUploading, remaining),
                    ),
                    
                    // Contador n/m
                    _buildCounter(theme, uploaded, total),
                    
                    // Indicador de error permanente
                    if (hasErrors) ...[
                      const SizedBox(width: GustaguaSpacing.sm),
                      _buildErrorIndicator(theme),
                    ],
                    
                    // Chevron para navegar
                    if (widget.onTap != null) ...[
                      const SizedBox(width: GustaguaSpacing.xs),
                      Icon(
                        Icons.chevron_right,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                        size: 20,
                      ),
                    ],
                  ],
                ),
                
                const SizedBox(height: GustaguaSpacing.xs),
                
                // Barra de progreso
                _buildProgressBar(theme, progress, hasErrors, isUploading),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusIcon(ThemeData theme, bool hasErrors, bool isUploading) {
    if (isUploading) {
      return const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          valueColor: AlwaysStoppedAnimation(GustaguaColors.primaryCyan),
        ),
      );
    }
    
    if (hasErrors) {
      return const Icon(
        Icons.cloud_off,
        color: GustaguaColors.warning,
        size: 18,
      );
    }
    
    return Icon(
      Icons.cloud_queue,
      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
      size: 18,
    );
  }

  Widget _buildStatusText(ThemeData theme, bool hasErrors, bool isUploading, int remaining) {
    String text;
    Color color;
    
    if (isUploading) {
      text = 'Subiendo reportes...';
      color = GustaguaColors.primaryCyan;
    } else if (hasErrors) {
      text = '${_status.failed} con error • ${_status.pending} pendientes';
      color = GustaguaColors.warning;
    } else {
      text = 'Pendientes de envío';
      color = theme.colorScheme.onSurface.withValues(alpha: 0.7);
    }
    
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w500,
      ),
    );
  }

  Widget _buildCounter(ThemeData theme, int uploaded, int total) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: GustaguaSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '$uploaded/$total',
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
  }

  Widget _buildErrorIndicator(ThemeData theme) {
    return Tooltip(
      message: '${_status.failed} reportes con error permanente',
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: GustaguaColors.error.withValues(alpha: 0.15),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.warning_amber_rounded,
          color: GustaguaColors.error,
          size: 14,
        ),
      ),
    );
  }

  Widget _buildProgressBar(ThemeData theme, double progress, bool hasErrors, bool isUploading) {
    final progressColor = hasErrors 
        ? GustaguaColors.warning
        : GustaguaColors.primaryCyan;
    
    final backgroundColor = theme.colorScheme.surfaceContainerHighest;
    
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 6,
        child: Stack(
          children: [
            // Background
            Container(color: backgroundColor),
            
            // Progress
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: progress.clamp(0.0, 1.0),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                decoration: BoxDecoration(
                  color: progressColor,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            
            // Error section (si hay errores, mostrar porción en rojo)
            if (hasErrors && _status.failed > 0)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: FractionallySizedBox(
                  widthFactor: (_status.failed / (_status.totalActive + _status.completed)).clamp(0.0, 1.0),
                  child: Container(
                    decoration: BoxDecoration(
                      color: GustaguaColors.error.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Banner de éxito que se muestra brevemente al completar.
class _SuccessBanner extends StatelessWidget {
  const _SuccessBanner({this.onTap});
  
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    return Material(
      color: GustaguaColors.success.withValues(alpha: 0.15),
      child: InkWell(
        onTap: onTap,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: GustaguaSpacing.md,
              vertical: GustaguaSpacing.sm,
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.check_circle,
                  color: GustaguaColors.success,
                  size: 18,
                ),
                const SizedBox(width: GustaguaSpacing.sm),
                Expanded(
                  child: Text(
                    'Sin reportes por subir',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: GustaguaColors.success,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
