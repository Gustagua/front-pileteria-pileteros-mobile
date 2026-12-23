import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';
import '../sync_overview.dart';
import '../sync_texts.dart';
import '../viewmodels/sync_status_controller.dart';

/// Un reporte o una visita que se está enviando o espera su turno.
class SyncPendingCard extends StatelessWidget {
  const SyncPendingCard({
    super.key,
    required this.group,
    required this.progress,
  });

  final SyncGroup group;
  final SyncProgress progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = progress.active;
    final activeHere =
        active != null && group.jobs.any((job) => job.id == active.jobId);
    final activePosition = activeHere
        ? group.photoPosition(active.jobId)
        : null;
    final lastError = _lastRetryError(group);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                group.title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: GustaguaSpacing.xs),
              Text(group.statusLabel, style: theme.textTheme.bodyMedium),
              if (group.photosTotal > 0) ...[
                const SizedBox(height: GustaguaSpacing.sm),
                Text(
                  syncPhotosProgressLabel(group.photosDone, group.photosTotal),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: GustaguaSpacing.xs),
                LinearProgressIndicator(
                  value: group.photosDone / group.photosTotal,
                  semanticsLabel: syncPhotosProgressLabel(
                    group.photosDone,
                    group.photosTotal,
                  ),
                ),
              ],
              if (activeHere && activePosition != null) ...[
                const SizedBox(height: GustaguaSpacing.sm),
                Text(
                  syncActivePhotoLabel(
                    position: activePosition,
                    total: group.photosTotal,
                    sentBytes: active.sentBytes,
                    totalBytes: active.totalBytes,
                  ),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: GustaguaSpacing.xs),
                LinearProgressIndicator(
                  value: active.totalBytes > 0
                      ? (active.sentBytes / active.totalBytes).clamp(0.0, 1.0)
                      : null,
                  semanticsLabel: syncActivePhotoLabel(
                    position: activePosition,
                    total: group.photosTotal,
                    sentBytes: active.sentBytes,
                    totalBytes: active.totalBytes,
                  ),
                ),
              ],
              if (lastError != null) ...[
                const SizedBox(height: GustaguaSpacing.sm),
                Text(
                  syncErrorText(lastError.code, isInvalid: false),
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  syncSupportCodeLabel(lastError.code),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// El último error de un intento que falló y se va a reintentar solo.
  JobError? _lastRetryError(SyncGroup group) {
    for (final job in group.jobs.reversed) {
      if (job.state == JobState.pending && job.lastError != null) {
        return job.lastError;
      }
    }
    return null;
  }
}

/// Lo que el servidor no va a aceptar así: motivo y acciones.
class SyncAttentionCard extends StatelessWidget {
  const SyncAttentionCard({
    super.key,
    required this.controller,
    required this.group,
    required this.onRetry,
    required this.onExport,
    required this.onDiscard,
    required this.onRetake,
  });

  final SyncStatusController controller;
  final SyncGroup group;
  final void Function(SyncJob job) onRetry;
  final void Function(SyncJob job) onExport;
  final void Function(SyncJob job) onDiscard;
  final void Function(SyncJob job) onRetake;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GustaguaRadius.md),
        side: BorderSide(color: theme.colorScheme.error, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              group.title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: GustaguaSpacing.xs),
            Text(group.statusLabel, style: theme.textTheme.bodyMedium),
            for (final job in group.invalidJobs)
              SyncInvalidJob(
                key: ValueKey('invalid-${job.id}'),
                label: syncJobLabel(group, job),
                job: job,
                busy: controller.isBusy(job.id),
                onRetry: () => onRetry(job),
                onExport: () => onExport(job),
                onDiscard: () => onDiscard(job),
                onRetake: job.type == JobType.photo
                    ? () => onRetake(job)
                    : null,
                retiredReason: controller.retiredReason?.call(job),
              ),
          ],
        ),
      ),
    );
  }
}

class SyncInvalidJob extends StatelessWidget {
  const SyncInvalidJob({
    super.key,
    required this.label,
    required this.job,
    required this.busy,
    required this.onRetry,
    required this.onExport,
    required this.onDiscard,
    this.onRetake,
    this.retiredReason,
  });

  final String label;
  final SyncJob job;
  final bool busy;
  final VoidCallback onRetry;
  final VoidCallback onExport;
  final VoidCallback onDiscard;
  final VoidCallback? onRetake;
  final String? retiredReason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = job.lastError?.code;
    final disabled = busy;
    // Lo dado de baja y lo que el servidor ya descartó no vuelven: solo se
    // exporta o se descarta.
    final gone = retiredReason != null || code == discardedPhotoCode;
    return Padding(
      padding: const EdgeInsets.only(top: GustaguaSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: GustaguaSpacing.xs),
                Text(
                  retiredReason ?? syncErrorText(code, isInvalid: true),
                  style: theme.textTheme.bodyMedium,
                ),
                if (code != null && code.isNotEmpty)
                  Text(
                    syncSupportCodeLabel(code),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: GustaguaSpacing.sm),
          Wrap(
            spacing: GustaguaSpacing.sm,
            runSpacing: GustaguaSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!gone)
                OutlinedButton(
                  onPressed: disabled ? null : onRetry,
                  style: _buttonStyle,
                  child: const Text(kSyncRetry),
                ),
              if (onRetake != null && !gone)
                OutlinedButton(
                  onPressed: disabled ? null : onRetake,
                  style: _buttonStyle,
                  child: const Text(kSyncRetakePhoto),
                ),
              OutlinedButton(
                onPressed: disabled ? null : onExport,
                style: _buttonStyle,
                child: const Text(kSyncExport),
              ),
              TextButton(
                onPressed: disabled ? null : onDiscard,
                style: _buttonStyle.merge(
                  TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                ),
                child: const Text(kSyncDiscard),
              ),
              if (busy)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static final ButtonStyle _buttonStyle = ButtonStyle(
    minimumSize: WidgetStateProperty.all(const Size(48, 48)),
  );
}

String syncJobLabel(SyncGroup group, SyncJob job) => switch (job.type) {
  JobType.report => 'Datos del reporte',
  JobType.photo =>
    'Foto ${group.photoPosition(job.id)} de ${group.photosTotal}',
  JobType.product => 'Producto agregado',
  JobType.visitEntry => 'Entrada de la visita',
  JobType.visitExit => 'Salida de la visita',
};
