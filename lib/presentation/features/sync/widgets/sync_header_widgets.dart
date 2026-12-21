import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import '../sync_overview.dart';
import '../sync_texts.dart';
import '../viewmodels/sync_status_controller.dart';
import 'sync_indicator.dart';

class SyncHeaderCard extends StatelessWidget {
  const SyncHeaderCard({
    super.key,
    required this.controller,
    required this.overview,
    required this.onSyncNow,
  });

  final SyncStatusController controller;
  final SyncOverview overview;
  final VoidCallback onSyncNow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = overview.progress;
    final lastFull = progress.lastFullSyncAt;
    final running = controller.isSyncingNow;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SyncIndicatorBar(state: overview.indicator),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              syncPendingBytesLabel(progress.pendingBytes),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: GustaguaSpacing.xs),
            Text(
              lastFull == null
                  ? kSyncNeverSynced
                  : syncLastFullSyncLabel(
                      formatSyncDateTime(lastFull.toLocal()),
                    ),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: running ? null : onSyncNow,
                icon: running
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
                label: Text(running ? kSyncNowRunning : kSyncNow),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SyncInfoBanner extends StatelessWidget {
  const SyncInfoBanner({super.key, required this.text, this.isError = false});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = isError
        ? scheme.errorContainer
        : scheme.secondaryContainer;
    final foreground = isError
        ? scheme.onErrorContainer
        : scheme.onSecondaryContainer;
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(GustaguaRadius.md),
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isError ? Icons.lock_outline : Icons.info_outline,
              color: foreground,
            ),
            const SizedBox(width: GustaguaSpacing.sm),
            Expanded(
              child: Text(
                text,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SyncSectionTitle extends StatelessWidget {
  const SyncSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
  }
}

/// Estado vacío o de error de la pantalla. Reemplaza al `EmptyState` de
/// `gustagua_ui`, cuyo subtítulo gris (4,0:1 en tema claro) no llega a AA.
/// (Provisorio: lib-ui#6 corrige el tema y después se vuelve a `EmptyState`.)
class SyncStateMessage extends StatelessWidget {
  const SyncStateMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurface;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.xxxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: color.withValues(alpha: 0.5)),
            const SizedBox(height: GustaguaSpacing.lg),
            Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(color: color),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            Text(
              subtitle,
              style: theme.textTheme.bodyMedium?.copyWith(color: color),
              textAlign: TextAlign.center,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: GustaguaSpacing.xxl),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
