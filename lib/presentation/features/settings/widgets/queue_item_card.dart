import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:intl/intl.dart';
import '../../../../domain/repositories/queue_repository.dart';

class QueueStatBadge extends StatelessWidget {
  const QueueStatBadge({
    super.key,
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.2),
            shape: BoxShape.circle,
          ),
          child: Text(
            '$count',
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

class QueueItemCard extends StatelessWidget {
  const QueueItemCard({
    super.key,
    required this.item,
    required this.onRetry,
    required this.onCancel,
    required this.onCopyId,
  });

  final QueueItem item;
  final VoidCallback onRetry;
  final VoidCallback onCancel;
  final VoidCallback onCopyId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dateFormat = DateFormat('dd/MM HH:mm:ss');

    return Card(
      margin: const EdgeInsets.symmetric(
        horizontal: GustaguaSpacing.md,
        vertical: GustaguaSpacing.xs,
      ),
      child: ExpansionTile(
        leading: _buildStatusIcon(),
        title: Text(
          'Reporte: ${item.reporteId.substring(0, 8)}...',
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          _getStatusText(),
          style: TextStyle(color: _getStatusColor(), fontSize: 12),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.all(GustaguaSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildInfoRow('ID Cola', item.id),
                _buildInfoRow('ID Reporte', item.reporteId),
                _buildInfoRow('Estado', item.status.name),
                _buildInfoRow('Creado', dateFormat.format(item.createdAt)),
                if (item.lastAttemptAt != null)
                  _buildInfoRow(
                    'Último intento',
                    dateFormat.format(item.lastAttemptAt!),
                  ),
                _buildInfoRow('Intentos', '${item.attemptCount}'),
                if (item.errorMessage != null && item.errorMessage!.isNotEmpty)
                  _buildErrorSection(theme),
                const SizedBox(height: GustaguaSpacing.md),
                _buildBackoffInfo(theme),
                const SizedBox(height: GustaguaSpacing.md),
                _buildActions(theme),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusIcon() {
    final color = _getStatusColor();
    IconData icon;

    switch (item.status) {
      case QueueItemStatus.pending:
        icon = Icons.schedule;
        break;
      case QueueItemStatus.uploading:
        icon = Icons.cloud_upload;
        break;
      case QueueItemStatus.failed:
        icon = Icons.error;
        break;
      case QueueItemStatus.completed:
        icon = Icons.check_circle;
        break;
    }

    return CircleAvatar(
      radius: 18,
      backgroundColor: color.withValues(alpha: 0.2),
      child: item.status == QueueItemStatus.uploading
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation(color),
              ),
            )
          : Icon(icon, color: color, size: 20),
    );
  }

  String _getStatusText() {
    switch (item.status) {
      case QueueItemStatus.pending:
        return 'Pendiente de envío';
      case QueueItemStatus.uploading:
        return 'Subiendo...';
      case QueueItemStatus.failed:
        return 'Error - ${item.attemptCount} intentos';
      case QueueItemStatus.completed:
        return 'Enviado correctamente';
    }
  }

  Color _getStatusColor() {
    switch (item.status) {
      case QueueItemStatus.pending:
        return Colors.orange;
      case QueueItemStatus.uploading:
        return GustaguaColors.primaryCyan;
      case QueueItemStatus.failed:
        return Colors.red;
      case QueueItemStatus.completed:
        return Colors.green;
    }
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 12),
            ),
          ),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }

  Widget _buildErrorSection(ThemeData theme) {
    return Container(
      margin: const EdgeInsets.only(top: GustaguaSpacing.sm),
      padding: const EdgeInsets.all(GustaguaSpacing.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.error_outline,
                size: 16,
                color: theme.colorScheme.error,
              ),
              const SizedBox(width: 4),
              Text(
                'Error',
                style: TextStyle(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            item.errorMessage ?? 'Sin detalles',
            style: TextStyle(
              fontSize: 11,
              color: theme.colorScheme.error,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackoffInfo(ThemeData theme) {
    if (item.status != QueueItemStatus.pending ||
        item.attemptCount == 0 ||
        item.lastAttemptAt == null) {
      return const SizedBox.shrink();
    }

    // Calcular tiempo restante de backoff
    const backoffBaseSeconds = 30;
    final backoffSeconds = backoffBaseSeconds * (1 << (item.attemptCount - 1));
    final nextAttempt = item.lastAttemptAt!.add(
      Duration(seconds: backoffSeconds),
    );
    final remaining = nextAttempt.difference(DateTime.now());

    if (remaining.isNegative) {
      return Container(
        padding: const EdgeInsets.all(GustaguaSpacing.sm),
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Row(
          children: [
            Icon(Icons.check, size: 16, color: Colors.green),
            SizedBox(width: 4),
            Text(
              'Listo para reintentar',
              style: TextStyle(color: Colors.green, fontSize: 12),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(GustaguaSpacing.sm),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Icon(Icons.timer, size: 16, color: Colors.orange),
          const SizedBox(width: 4),
          Text(
            'Reintento en ${_formatDuration(remaining)}',
            style: const TextStyle(color: Colors.orange, fontSize: 12),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration duration) {
    if (duration.inMinutes > 0) {
      return '${duration.inMinutes}m ${duration.inSeconds % 60}s';
    }
    return '${duration.inSeconds}s';
  }

  Widget _buildActions(ThemeData theme) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton.icon(
          onPressed: onCopyId,
          icon: const Icon(Icons.copy, size: 16),
          label: const Text('Copiar ID'),
        ),
        if (item.status == QueueItemStatus.failed ||
            item.status == QueueItemStatus.pending)
          TextButton.icon(
            onPressed: onCancel,
            icon: Icon(
              Icons.delete_outline,
              size: 16,
              color: theme.colorScheme.error,
            ),
            label: Text(
              'Cancelar',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (item.status == QueueItemStatus.failed)
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.replay, size: 16),
            label: const Text('Reintentar'),
          ),
      ],
    );
  }
}
