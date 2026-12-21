import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/service_locator.dart';
import '../../../../data/services/diagnostics_collector.dart';
import '../../../../data/services/failed_report_exporter.dart';
import '../../../../domain/repositories/queue_repository.dart';
import '../../../../infra/sync/sync_events.dart';
import '../../../../infra/sync/sync_state_bus.dart';
import 'worker_logs_view.dart';

/// Vista de debug para inspeccionar la cola de subida.
///
/// Muestra:
/// - Estado de cada item en cola
/// - Errores detallados
/// - Intentos y backoff restante
/// - Opción de reintentar o cancelar items
class QueueDebugView extends StatefulWidget {
  const QueueDebugView({super.key});

  @override
  State<QueueDebugView> createState() => _QueueDebugViewState();
}

class _QueueDebugViewState extends State<QueueDebugView> {
  List<QueueItem> _items = [];
  bool _isLoading = true;
  String? _error;
  Timer? _refreshTimer;
  bool _isExporting = false;
  StreamSubscription<SyncEvent>? _syncSub;
  
  // Filtro activo - por defecto NO muestra completados
  QueueItemStatus? _filterStatus;
  bool _hideCompleted = true;

  @override
  void initState() {
    super.initState();
    _loadItems();
    
    // Suscribirse al bus de eventos de sync
    _syncSub = SyncStateBus().stream.listen(_onSyncEvent);
    
    // Auto-refresh cada 5 segundos como fallback
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _loadItems();
    });
  }
  
  void _onSyncEvent(SyncEvent event) {
    // Refrescar ante cualquier evento de item o ciclo
    if (event is ItemStarted ||
        event is ItemProgress ||
        event is ItemSucceeded ||
        event is ItemRetryScheduled ||
        event is ItemFailed ||
        event is SyncCycleStarted ||
        event is SyncCycleCompleted ||
        event is QueueItemAdded ||
        event is QueueItemRemoved ||
        event is QueueCleared) {
      _loadItems();
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _syncSub?.cancel();
    super.dispose();
  }

  Future<void> _loadItems() async {
    final result = await sl.queueRepository.getQueueItems();
    
    if (!mounted) return;
    
    result.when(
      success: (items) {
        setState(() {
          _items = items;
          _isLoading = false;
          _error = null;
        });
      },
      failure: (error) {
        setState(() {
          _error = error.message;
          _isLoading = false;
        });
      },
    );
  }

  List<QueueItem> get _filteredItems {
    var items = _items;
    
    // Ocultar completados si está activo
    if (_hideCompleted) {
      items = items.where((i) => i.status != QueueItemStatus.completed).toList();
    }
    
    // Aplicar filtro de estado específico
    if (_filterStatus != null) {
      items = items.where((i) => i.status == _filterStatus).toList();
    }
    
    return items;
  }
  
  int get _failedCount => _items.where((i) => i.status == QueueItemStatus.failed).length;

  int get _nonCompletedCount => _items
      .where((i) => FailedReportExporter.nonCompletedStatuses.contains(i.status))
      .length;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    return Scaffold(
      appBar: AppBar(
        title: const Text('Debug Cola de Subida'),
        actions: [
          IconButton(
            icon: const Icon(Icons.cloud_sync),
            onPressed: _processAll,
            tooltip: 'Sincronizar cola',
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadItems,
            tooltip: 'Refrescar',
          ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              switch (value) {
                case 'process':
                  await _processAll();
                  break;
                case 'clear':
                  await _clearCompleted();
                  break;
                case 'retry_all':
                  await _retryAllFailed();
                  break;
                case 'export_failed':
                  await _exportReports(onlyFailed: true);
                  break;
                case 'export_pending':
                  await _exportReports(onlyFailed: false);
                  break;
                case 'view_logs':
                  await Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const WorkerLogsView(),
                    ),
                  );
                  break;
                case 'toggle_completed':
                  setState(() => _hideCompleted = !_hideCompleted);
                  break;
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'process',
                child: ListTile(
                  leading: Icon(Icons.play_arrow),
                  title: Text('Procesar cola'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'retry_all',
                child: ListTile(
                  leading: Icon(Icons.replay),
                  title: Text('Reintentar fallidos'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'export_failed',
                enabled: _failedCount > 0,
                child: ListTile(
                  leading: Icon(
                    Icons.file_download,
                    color: _failedCount > 0 ? null : Colors.grey,
                  ),
                  title: Text('Exportar fallidos ($_failedCount)'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'export_pending',
                enabled: _nonCompletedCount > 0,
                child: ListTile(
                  leading: Icon(
                    Icons.archive,
                    color: _nonCompletedCount > 0 ? null : Colors.grey,
                  ),
                  title: Text('Exportar pendientes ($_nonCompletedCount)'),
                  subtitle: const Text(
                    'Incluye logs + diagnostics',
                    style: TextStyle(fontSize: 10),
                  ),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'view_logs',
                child: ListTile(
                  leading: Icon(Icons.bug_report),
                  title: Text('Ver logs del worker'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'toggle_completed',
                child: ListTile(
                  leading: Icon(_hideCompleted ? Icons.visibility : Icons.visibility_off),
                  title: Text(_hideCompleted ? 'Mostrar completados' : 'Ocultar completados'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'clear',
                child: ListTile(
                  leading: Icon(Icons.cleaning_services),
                  title: Text('Limpiar completados'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Stats header
          _buildStatsHeader(theme),
          
          // Filter chips
          _buildFilterChips(theme),
          
          // List
          Expanded(
            child: _buildContent(theme),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsHeader(ThemeData theme) {
    final stats = _getStats();
    
    return Container(
      padding: const EdgeInsets.all(GustaguaSpacing.md),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _StatBadge(
            label: 'Pendientes',
            count: stats['pending'] ?? 0,
            color: Colors.orange,
          ),
          _StatBadge(
            label: 'Subiendo',
            count: stats['uploading'] ?? 0,
            color: GustaguaColors.primaryCyan,
          ),
          _StatBadge(
            label: 'Fallidos',
            count: stats['failed'] ?? 0,
            color: Colors.red,
          ),
          _StatBadge(
            label: 'Completados',
            count: stats['completed'] ?? 0,
            color: Colors.green,
          ),
        ],
      ),
    );
  }

  Map<String, int> _getStats() {
    final stats = <String, int>{
      'pending': 0,
      'uploading': 0,
      'failed': 0,
      'completed': 0,
    };
    
    for (final item in _items) {
      stats[item.status.name] = (stats[item.status.name] ?? 0) + 1;
    }
    
    return stats;
  }

  Widget _buildFilterChips(ThemeData theme) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        horizontal: GustaguaSpacing.md,
        vertical: GustaguaSpacing.sm,
      ),
      child: Row(
        children: [
          FilterChip(
            label: const Text('Todos'),
            selected: _filterStatus == null,
            onSelected: (_) => setState(() => _filterStatus = null),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Pendientes'),
            selected: _filterStatus == QueueItemStatus.pending,
            onSelected: (_) => setState(() => _filterStatus = QueueItemStatus.pending),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Subiendo'),
            selected: _filterStatus == QueueItemStatus.uploading,
            onSelected: (_) => setState(() => _filterStatus = QueueItemStatus.uploading),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Fallidos'),
            selected: _filterStatus == QueueItemStatus.failed,
            onSelected: (_) => setState(() => _filterStatus = QueueItemStatus.failed),
          ),
          if (!_hideCompleted) ...[
            const SizedBox(width: 8),
            FilterChip(
              label: const Text('Completados'),
              selected: _filterStatus == QueueItemStatus.completed,
              onSelected: (_) => setState(() => _filterStatus = QueueItemStatus.completed),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildContent(ThemeData theme) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 64, color: theme.colorScheme.error),
            const SizedBox(height: 16),
            Text('Error: $_error'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _loadItems,
              child: const Text('Reintentar'),
            ),
          ],
        ),
      );
    }
    
    final items = _filteredItems;
    
    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.inbox,
              size: 64,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            Text(
              _filterStatus == null
                  ? 'Cola vacía'
                  : 'Sin items ${_filterStatus!.name}',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      );
    }
    
    return RefreshIndicator(
      onRefresh: _loadItems,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 80),
        itemCount: items.length,
        itemBuilder: (context, index) {
          return _QueueItemCard(
            item: items[index],
            onRetry: () => _retryItem(items[index].id),
            onCancel: () => _cancelItem(items[index].id),
            onCopyId: () => _copyToClipboard(items[index].reporteId),
          );
        },
      ),
    );
  }

  Future<void> _exportReports({required bool onlyFailed}) async {
    if (_isExporting) return;

    setState(() => _isExporting = true);
    final messenger = ScaffoldMessenger.of(context);
    final label = onlyFailed ? 'fallidos' : 'pendientes';

    try {
      messenger.showSnackBar(
        SnackBar(content: Text('Exportando reportes $label...')),
      );

      final directory = await getApplicationDocumentsDirectory();

      // Para "pendientes" tambien adjuntamos diagnostics + worker logs:
      // es la exportacion que el usuario manda cuando hay un piletero stuck.
      final diagnostics = DiagnosticsCollector(
        queueRepository: sl.queueRepository,
        configBox: sl.configBox,
      );

      final exporter = FailedReportExporter(
        queueRepository: sl.queueRepository,
        reportLocalDataSource: sl.reportLocalDataSource,
        draftsBox: sl.draftsBox,
        exportDirectory: directory.path,
        diagnosticsCollector: diagnostics,
        workerLogsBox: sl.workerLogsBox,
      );

      final result = onlyFailed
          ? await exporter.exportAllFailed()
          : await exporter.exportAllNonCompleted();

      messenger.hideCurrentSnackBar();

      if (!mounted) return;

      final shouldShare = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Exportación completada'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Se exportaron ${result.exportedCount} reportes.'),
              if (result.failedCount > 0)
                Text(
                  '${result.failedCount} reportes no pudieron exportarse.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 12),
              Text(
                'Archivo: ${result.zipPath.split('/').last}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cerrar'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.share),
              label: const Text('Compartir'),
            ),
          ],
        ),
      );

      if (shouldShare == true) {
        await Share.shareXFiles(
          [XFile(result.zipPath)],
          subject: 'Reportes $label GPG',
        );
      }
    } catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Error al exportar: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  Future<void> _processAll() async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Agendando procesamiento de cola...')),
    );
    
    // Agendar procesamiento vía WorkManager usando service locator
    // El procesamiento ocurre en background y funciona con app cerrada
    await sl.backgroundSync.scheduleImmediateSync();
    
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Cola agendada. WorkManager procesará en background.'),
      ),
    );
    
    // Refrescar después de un momento para ver cambios
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) _loadItems();
    });
  }

  Future<void> _clearCompleted() async {
    final result = await sl.queueRepository.clearCompleted();
    
    result.when(
      success: (count) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$count items eliminados')),
        );
        _loadItems();
      },
      failure: (error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${error.message}'),
            backgroundColor: Colors.red,
          ),
        );
      },
    );
  }

  Future<void> _retryAllFailed() async {
    final failedItems = _items.where((i) => i.status == QueueItemStatus.failed);
    var count = 0;
    
    for (final item in failedItems) {
      final result = await sl.queueRepository.retry(item.id);
      if (result.isSuccess) count++;
    }
    
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$count items reactivados')),
      );
      unawaited(_loadItems());
    }
  }

  Future<void> _retryItem(String id) async {
    final result = await sl.queueRepository.retry(id);
    
    result.when(
      success: (_) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Item reactivado')),
        );
        _loadItems();
      },
      failure: (error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${error.message}'),
            backgroundColor: Colors.red,
          ),
        );
      },
    );
  }

  Future<void> _cancelItem(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Cancelar envío?'),
        content: const Text(
          'El reporte será eliminado de la cola y no se enviará. '
          'Los datos locales se mantendrán.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sí, cancelar'),
          ),
        ],
      ),
    );
    
    if (confirm != true) return;
    
    final result = await sl.queueRepository.cancel(id);
    
    result.when(
      success: (_) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Item eliminado')),
        );
        _loadItems();
      },
      failure: (error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${error.message}'),
            backgroundColor: Colors.red,
          ),
        );
      },
    );
  }

  void _copyToClipboard(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('ID copiado al portapapeles')),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// WIDGETS AUXILIARES
// ══════════════════════════════════════════════════════════════════════════════

class _StatBadge extends StatelessWidget {
  const _StatBadge({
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
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }
}

class _QueueItemCard extends StatelessWidget {
  const _QueueItemCard({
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
          style: TextStyle(
            color: _getStatusColor(),
            fontSize: 12,
          ),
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
              style: const TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 12,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12),
            ),
          ),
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
    final nextAttempt = item.lastAttemptAt!.add(Duration(seconds: backoffSeconds));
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
            icon: Icon(Icons.delete_outline, size: 16, color: theme.colorScheme.error),
            label: Text('Cancelar', style: TextStyle(color: theme.colorScheme.error)),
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
