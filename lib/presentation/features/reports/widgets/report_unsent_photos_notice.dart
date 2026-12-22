import 'package:flutter/material.dart';

import '../../sync/sync_texts.dart';
import 'report_card.dart' show ViewSyncHint, kReportCardViewSyncLabel;

/// Aviso del detalle de un reporte: hay fotos que se ven desde el teléfono
/// porque todavía no se enviaron (mobile#140). Todo el aviso abre
/// «Sincronización».
///
/// Con [needsAttention] dice además «Necesita atención», con el mismo ícono y
/// color que ese estado en las listas.
class UnsentPhotosNotice extends StatelessWidget {
  const UnsentPhotosNotice({
    super.key,
    required this.count,
    required this.needsAttention,
    required this.onOpenSync,
  });

  final int count;
  final bool needsAttention;
  final VoidCallback? onOpenSync;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = needsAttention
        ? theme.colorScheme.error
        : theme.colorScheme.onSurface;
    final text = syncUnsentPhotosLabel(count);
    final open = onOpenSync;
    // Un segundo toque con la pantalla ya abriéndose no abre otra.
    final onTap = open == null
        ? null
        : () {
            if (ModalRoute.of(context)?.isCurrent == false) return;
            open();
          };
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      label: [
        if (needsAttention) '$kSyncStatusNeedsAttention.',
        '$text.',
        '$kReportCardViewSyncLabel: abre $kSyncScreenTitle',
      ].join(' '),
      onTap: onTap,
      excludeSemantics: true,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  needsAttention ? Icons.error_outline : Icons.smartphone,
                  size: 20,
                  color: color,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (needsAttention)
                        Text(
                          kSyncStatusNeedsAttention,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: color,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      Text(
                        text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      ViewSyncHint(color: theme.colorScheme.primary),
                    ],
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
