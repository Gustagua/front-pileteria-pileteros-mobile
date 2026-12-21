import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/service_locator.dart';
import '../../../../data/services/diagnostics_collector.dart';
import '../../../../data/services/failed_report_exporter.dart';
import '../../../../domain/repositories/queue_repository.dart';
import '../../../../infra/sync/sync_events.dart';
import '../../../../infra/sync/sync_state_bus.dart';
import 'worker_logs_view.dart';
import '../widgets/queue_debug_header.dart';
import '../widgets/queue_debug_menu.dart';
import '../widgets/queue_item_card.dart';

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

  /// Acciones del menú del AppBar (los valores los define [QueueDebugMenu]).
  Future<void> _onMenuSelected(String value) async {
    switch (value) {
      case 'process':
        await _processAll();
      case 'clear':
        await _clearCompleted();
      case 'retry_all':
        await _retryAllFailed();
      case 'export_failed':
        await _exportReports(onlyFailed: true);
      case 'export_pending':
        await _exportReports(onlyFailed: false);
      case 'view_logs':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const WorkerLogsView()),
        );
      case 'toggle_completed':
        setState(() => _hideCompleted = !_hideCompleted);
    }
  }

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
          QueueDebugMenu(
            failedCount: _failedCount,
            nonCompletedCount: _nonCompletedCount,
            hideCompleted: _hideCompleted,
            onSelected: _onMenuSelected,
          ),
        ],
      ),
      body: Column(
        children: [
          // Stats header
          QueueStatsHeader(stats: _getStats()),
          
          // Filter chips
          QueueFilterChips(
            selected: _filterStatus,
            hideCompleted: _hideCompleted,
            onSelected: (status) => setState(() => _filterStatus = status),
          ),
          
          // List
          Expanded(
            child: _buildContent(theme),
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
          return QueueItemCard(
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
