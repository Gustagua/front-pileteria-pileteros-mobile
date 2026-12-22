import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/service_locator.dart';
import '../../../../infra/logging/models/log_entry.dart';

/// Vista de inspeccion de logs persistidos (main + worker).
///
/// Permite filtrar por nivel y source, compartir como .txt o .json
/// (via share sheet — incluye WhatsApp), y limpiar los logs.
class WorkerLogsView extends StatefulWidget {
  const WorkerLogsView({super.key});

  @override
  State<WorkerLogsView> createState() => _WorkerLogsViewState();
}

class _WorkerLogsViewState extends State<WorkerLogsView> {
  String? _levelFilter;
  String? _sourceFilter;
  bool _isSharing = false;

  static const _levels = ['DEBUG', 'INFO', 'WARN', 'ERROR'];
  static const _sources = ['main', 'worker'];

  List<LogEntry> _filtered(Iterable<LogEntry> all) {
    var list = all.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (_levelFilter != null) {
      list = list.where((e) => e.level == _levelFilter).toList();
    }
    if (_sourceFilter != null) {
      list = list.where((e) => e.source == _sourceFilter).toList();
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final box = sl.workerLogsBox;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Logs del Worker'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() {}),
            tooltip: 'Refrescar',
          ),
          PopupMenuButton<String>(
            onSelected: _onAction,
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'share_txt',
                child: ListTile(
                  leading: Icon(Icons.text_snippet),
                  title: Text('Compartir como .txt'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'share_json',
                child: ListTile(
                  leading: Icon(Icons.data_object),
                  title: Text('Compartir como .json'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'clear',
                child: ListTile(
                  leading: Icon(Icons.delete_forever, color: Colors.red),
                  title: Text('Limpiar logs'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: ValueListenableBuilder(
        valueListenable: box.listenable(),
        builder: (context, _, _) {
          final entries = _filtered(box.values);
          return Column(
            children: [
              _buildFilters(theme),
              Expanded(
                child: entries.isEmpty
                    ? _buildEmpty(theme)
                    : ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (_, i) => _LogTile(entry: entries[i]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFilters(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: const Text('Todos los niveles'),
                  selected: _levelFilter == null,
                  onSelected: (_) => setState(() => _levelFilter = null),
                ),
                ..._levels.map((l) => Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: FilterChip(
                        label: Text(l),
                        selected: _levelFilter == l,
                        onSelected: (_) => setState(
                          () => _levelFilter = _levelFilter == l ? null : l,
                        ),
                        backgroundColor: _levelColor(l).withValues(alpha: 0.1),
                      ),
                    )),
              ],
            ),
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: const Text('Ambos isolates'),
                  selected: _sourceFilter == null,
                  onSelected: (_) => setState(() => _sourceFilter = null),
                ),
                ..._sources.map((s) => Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: FilterChip(
                        label: Text(s),
                        selected: _sourceFilter == s,
                        onSelected: (_) => setState(
                          () => _sourceFilter = _sourceFilter == s ? null : s,
                        ),
                      ),
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(ThemeData theme) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.inbox,
              size: 64, color: theme.colorScheme.onSurface.withValues(alpha: 0.3)),
          const SizedBox(height: 12),
          Text(
            'No hay logs registrados',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _onAction(String value) async {
    switch (value) {
      case 'share_txt':
        await _share(asText: true);
        break;
      case 'share_json':
        await _share(asText: false);
        break;
      case 'clear':
        await _clear();
        break;
    }
  }

  Future<void> _share({required bool asText}) async {
    if (_isSharing) return;
    _isSharing = true;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final box = sl.workerLogsBox;
      final all = _filtered(box.values);

      if (all.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text('No hay logs para compartir')),
        );
        return;
      }

      final dir = await getApplicationDocumentsDirectory();
      final ts = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final ext = asText ? 'txt' : 'json';
      final path = p.join(dir.path, 'worker_logs_$ts.$ext');

      String content;
      if (asText) {
        final buf = StringBuffer();
        buf.writeln('═══════════════════════════════════════════════════════════');
        buf.writeln('WORKER LOGS - ${all.length} entradas');
        buf.writeln(
            'Exportado: ${DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now())}');
        if (_levelFilter != null) buf.writeln('Filtro nivel: $_levelFilter');
        if (_sourceFilter != null) buf.writeln('Filtro source: $_sourceFilter');
        buf.writeln('═══════════════════════════════════════════════════════════');
        buf.writeln();
        for (final e in all) {
          final tsStr = DateFormat('yyyy-MM-dd HH:mm:ss.SSS').format(e.timestamp);
          buf.writeln(
              '[$tsStr] [${e.level}] [${e.source}/${e.tag}] [${e.runId}] ${e.message}');
          if (e.contextJson != null && e.contextJson!.isNotEmpty) {
            buf.writeln('    ctx: ${e.contextJson}');
          }
        }
        content = buf.toString();
      } else {
        content = const JsonEncoder.withIndent('  ')
            .convert(all.map((e) => e.toJson()).toList());
      }

      await File(path).writeAsString(content);
      await Share.shareXFiles(
        [XFile(path)],
        subject: 'Worker logs GPG',
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Error al compartir: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      _isSharing = false;
    }
  }

  Future<void> _clear() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('¿Limpiar logs?'),
        content: const Text(
          'Se eliminaran todos los logs persistidos. Esta accion no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Limpiar'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await sl.workerLogsBox.clear();
    if (mounted) setState(() {});
  }

  Color _levelColor(String level) {
    switch (level) {
      case 'ERROR':
        return Colors.red;
      case 'WARN':
        return Colors.orange;
      case 'INFO':
        return Colors.blue;
      case 'DEBUG':
        return Colors.grey;
      default:
        return Colors.grey;
    }
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile({required this.entry});

  final LogEntry entry;

  static final _dateFmt = DateFormat('dd/MM HH:mm:ss.SSS');

  Color _color(BuildContext ctx) {
    switch (entry.level) {
      case 'ERROR':
        return Colors.red;
      case 'WARN':
        return Colors.orange;
      case 'INFO':
        return Colors.blue;
      case 'DEBUG':
      default:
        return Theme.of(ctx).colorScheme.onSurface.withValues(alpha: 0.5);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _color(context);
    final hasCtx = entry.contextJson != null && entry.contextJson!.isNotEmpty;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: ExpansionTile(
        leading: Container(
          width: 8,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        title: Text(
          entry.message,
          style: theme.textTheme.bodyMedium,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${_dateFmt.format(entry.timestamp)}  ·  ${entry.level}  ·  ${entry.source}/${entry.tag}  ·  run=${entry.runId}',
          style: theme.textTheme.labelSmall?.copyWith(color: color),
        ),
        children: [
          if (hasCtx)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: SelectableText(
                  entry.contextJson!,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                  ),
                ),
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Sin contexto adicional',
                style: TextStyle(fontStyle: FontStyle.italic),
              ),
            ),
        ],
      ),
    );
  }
}
