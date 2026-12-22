// lib/presentation/features/sync/widgets/sync_status_row.dart
//
// El estado real del envío de un reporte en las listas de piletas y de
// reportes (SYNC-32, mobile#73).

import 'package:flutter/material.dart';

import '../sync_overview.dart';

/// El estado real del envío de un reporte (SYNC-32): icono y texto, sin
/// depender solo del color («Necesita atención» va además con su ícono y en
/// negrita).
class ReportSyncStatusRow extends StatelessWidget {
  const ReportSyncStatusRow({super.key, required this.group});

  final SyncGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final attention = group.status == SyncGroupStatus.needsAttention;
    final color = attention
        ? theme.colorScheme.error
        : theme.colorScheme.onSurface.withValues(alpha: 0.8);
    final icon = switch (group.status) {
      SyncGroupStatus.onPhone => Icons.smartphone,
      SyncGroupStatus.sending => Icons.cloud_upload_outlined,
      SyncGroupStatus.sentMissingPhotos => Icons.cloud_done_outlined,
      SyncGroupStatus.needsAttention => Icons.error_outline,
    };
    return Semantics(
      container: true,
      label: 'Estado del envío: ${group.statusLabel}',
      excludeSemantics: true,
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              group.statusLabel,
              style: theme.textTheme.bodySmall?.copyWith(
                color: color,
                fontWeight: attention ? FontWeight.bold : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
