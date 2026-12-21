import 'package:flutter/material.dart';

/// Menú de acciones de la vista de debug de la cola de subida.
///
/// Los valores que emite `onSelected` son: `process`, `clear`, `retry_all`,
/// `export_failed`, `export_pending`, `view_logs` y `toggle_completed`.
class QueueDebugMenu extends StatelessWidget {
  const QueueDebugMenu({
    super.key,
    required this.failedCount,
    required this.nonCompletedCount,
    required this.hideCompleted,
    required this.onSelected,
  });

  final int failedCount;
  final int nonCompletedCount;
  final bool hideCompleted;
  final PopupMenuItemSelected<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: onSelected,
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
          enabled: failedCount > 0,
          child: ListTile(
            leading: Icon(
              Icons.file_download,
              color: failedCount > 0 ? null : Colors.grey,
            ),
            title: Text('Exportar fallidos ($failedCount)'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: 'export_pending',
          enabled: nonCompletedCount > 0,
          child: ListTile(
            leading: Icon(
              Icons.archive,
              color: nonCompletedCount > 0 ? null : Colors.grey,
            ),
            title: Text('Exportar pendientes ($nonCompletedCount)'),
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
            leading: Icon(
              hideCompleted ? Icons.visibility : Icons.visibility_off,
            ),
            title: Text(
              hideCompleted ? 'Mostrar completados' : 'Ocultar completados',
            ),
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
    );
  }
}
