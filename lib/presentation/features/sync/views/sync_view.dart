// lib/presentation/features/sync/views/sync_view.dart
//
// Pantalla «Sincronización» (SYNC-32, informe §5.10): lo pendiente agrupado por
// reporte o visita con su avance por foto y por bytes; lo que necesita
// atención, con el motivo en lenguaje llano y «Reintentar», «Exportar» y
// «Descartar»; MB por subir; última sincronización completa y «Sincronizar
// ahora».
//
// Casos que cubre: sin pendientes, cargando, error de lectura, sin red, sin
// sesión, enviando, inválido, doble toque, falla a mitad de una acción, dos
// acciones seguidas, volver y reentrar, listas y textos largos (texto al 200 %).

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import '../sync_overview.dart';
import '../sync_texts.dart';
import '../viewmodels/sync_status_controller.dart';
import '../widgets/sync_indicator.dart';

class SyncView extends StatefulWidget {
  const SyncView({super.key, required this.controller});

  /// Quien abre la pantalla es dueño del controlador: la pantalla no lo cierra.
  final SyncStatusController controller;

  /// Abre la pantalla.
  static Future<void> open(
    BuildContext context,
    SyncStatusController controller,
  ) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SyncView(controller: controller)),
    );
  }

  @override
  State<SyncView> createState() => _SyncViewState();
}

class _SyncViewState extends State<SyncView> {
  SyncStatusController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.start();
  }

  void _say(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _report(
    SyncActionOutcome outcome, {
    String? done,
    required String failed,
  }) {
    switch (outcome) {
      case SyncActionOutcome.done:
        if (done != null) _say(done);
      case SyncActionOutcome.failed:
        _say(failed);
      case SyncActionOutcome.ignored:
        break;
    }
  }

  Future<void> _syncNow() async {
    final outcome = await _c.syncNow();
    _report(outcome, failed: kSyncNowFailed);
  }

  Future<void> _retry(SyncJob job) async {
    final outcome = await _c.retry(job.id);
    _report(outcome, done: kSyncRetryDone, failed: kSyncRetryFailed);
  }

  Future<void> _export(SyncGroup group, SyncJob job) async {
    final outcome = await _c.export(job.id);
    _report(
      outcome,
      done: syncExportDone(group.title),
      failed: kSyncExportFailed,
    );
  }

  Future<void> _retake(SyncJob job) async {
    final outcome = await _c.retakePhoto(job.id);
    _report(outcome, done: kSyncRetakeDone, failed: kSyncRetakeFailed);
  }

  Future<void> _discard(SyncGroup group, SyncJob job) async {
    final dependents = _c.dependentsOf(job);
    // Una foto se nombra por su lugar en el reporte (con dos inválidas, el
    // piletero tiene que saber cuál descarta).
    final jobTitle = job.type == JobType.photo ? _jobLabel(group, job) : null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _DiscardDialog(
        controller: _c,
        group: group,
        job: job,
        jobTitle: jobTitle,
        dependents: dependents,
      ),
    );
    if (confirmed != true || !mounted) return;
    final outcome = await _c.discard(job.id);
    _report(
      outcome,
      done: syncDiscardDone(jobTitle: jobTitle, groupTitle: group.title),
      failed: kSyncDiscardFailed,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text(kSyncScreenTitle)),
      body: ListenableBuilder(
        listenable: _c,
        builder: (context, _) => _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final overview = _c.overview;
    if (overview == null) {
      if (_c.status == SyncLoadStatus.failed) {
        return Column(
          children: [
            if (_c.indicator.kind != SyncIndicatorKind.unknown)
              SyncIndicatorBar(state: _c.indicator),
            Expanded(
              child: SingleChildScrollView(
                child: _StateMessage(
                  icon: Icons.sync_problem,
                  title: kSyncLoadErrorTitle,
                  subtitle: kSyncLoadErrorBody,
                  actionLabel: kSyncRetry,
                  onAction: _c.refresh,
                ),
              ),
            ),
          ],
        );
      }
      return Center(
        child: Semantics(
          label: kSyncLoading,
          child: const CircularProgressIndicator(),
        ),
      );
    }

    final rows = <WidgetBuilder>[
      (_) =>
          _HeaderCard(controller: _c, overview: overview, onSyncNow: _syncNow),
      if (_c.isListStale) (_) => const _InfoBanner(text: kSyncStaleBanner),
      if (overview.progress.phase == SyncPhase.needsSession)
        (_) => const _InfoBanner(text: kSyncNeedsSession, isError: true),
      if (overview.isEmpty)
        (_) => const _StateMessage(
          icon: Icons.cloud_done_outlined,
          title: kSyncEmptyTitle,
          subtitle: kSyncEmptyBody,
        ),
      if (overview.attention.isNotEmpty) ...[
        (_) => const _SectionTitle(kSyncAttentionSection),
        for (final group in overview.attention)
          (_) => _AttentionCard(
            key: ValueKey('attention-${group.key}'),
            controller: _c,
            group: group,
            onRetry: _retry,
            onExport: (job) => _export(group, job),
            onDiscard: (job) => _discard(group, job),
            onRetake: _retake,
          ),
      ],
      if (overview.pending.isNotEmpty) ...[
        (_) => const _SectionTitle(kSyncPendingSection),
        for (final group in overview.pending)
          (_) => _PendingCard(
            key: ValueKey('pending-${group.key}'),
            group: group,
            progress: overview.progress,
          ),
      ],
    ];

    return RefreshIndicator(
      onRefresh: _c.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        itemCount: rows.length,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.only(bottom: GustaguaSpacing.md),
          child: rows[index](context),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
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

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.text, this.isError = false});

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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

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

/// Un reporte o una visita que se está enviando o espera su turno.
class _PendingCard extends StatelessWidget {
  const _PendingCard({super.key, required this.group, required this.progress});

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
class _AttentionCard extends StatelessWidget {
  const _AttentionCard({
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
              _InvalidJob(
                key: ValueKey('invalid-${job.id}'),
                label: _jobLabel(group, job),
                job: job,
                busy: controller.isBusy(job.id),
                onRetry: () => onRetry(job),
                onExport: () => onExport(job),
                onDiscard: () => onDiscard(job),
                onRetake: job.type == JobType.photo
                    ? () => onRetake(job)
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}

String _jobLabel(SyncGroup group, SyncJob job) => switch (job.type) {
  JobType.report => 'Datos del reporte',
  JobType.photo =>
    'Foto ${group.photoPosition(job.id)} de ${group.photosTotal}',
  JobType.product => 'Producto agregado',
  JobType.visitEntry => 'Entrada de la visita',
  JobType.visitExit => 'Salida de la visita',
};

class _InvalidJob extends StatelessWidget {
  const _InvalidJob({
    super.key,
    required this.label,
    required this.job,
    required this.busy,
    required this.onRetry,
    required this.onExport,
    required this.onDiscard,
    this.onRetake,
  });

  final String label;
  final SyncJob job;
  final bool busy;
  final VoidCallback onRetry;
  final VoidCallback onExport;
  final VoidCallback onDiscard;
  final VoidCallback? onRetake;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = job.lastError?.code;
    final disabled = busy;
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
                  syncErrorText(code, isInvalid: true),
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
              OutlinedButton(
                onPressed: disabled ? null : onRetry,
                style: _buttonStyle,
                child: const Text(kSyncRetry),
              ),
              if (onRetake != null)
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

// ---------------------------------------------------------------------------

/// Confirmación de «Descartar»: avisa qué más se descarta con el trabajo, no se
/// puede deshacer y ofrece exportar antes.
class _DiscardDialog extends StatefulWidget {
  const _DiscardDialog({
    required this.controller,
    required this.group,
    required this.job,
    required this.jobTitle,
    required this.dependents,
  });

  final SyncStatusController controller;
  final SyncGroup group;

  /// «Foto 2 de 3» si el trabajo es una foto; `null` si se descarta el grupo.
  final String? jobTitle;
  final SyncJob job;
  final List<SyncJob> dependents;

  @override
  State<_DiscardDialog> createState() => _DiscardDialogState();
}

/// Botones de texto del diálogo. Con el color del tema (turquesa) sobre el
/// fondo del diálogo el contraste es de 3,7:1; con el color del texto, AA.
/// (Provisorio: lib-ui#6 corrige el tema y después se saca esto.)
ButtonStyle _dialogButtonStyle(BuildContext context) => TextButton.styleFrom(
  minimumSize: const Size(48, 48),
  foregroundColor: Theme.of(context).colorScheme.onSurface,
);

class _DiscardDialogState extends State<_DiscardDialog> {
  bool _exporting = false;
  String? _exportMessage;

  Future<void> _export() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportMessage = null;
    });
    SyncActionOutcome outcome;
    try {
      outcome = await widget.controller.export(widget.job.id);
    } finally {
      // Pase lo que pase, el botón vuelve a habilitarse.
      if (mounted) setState(() => _exporting = false);
    }
    if (!mounted) return;
    setState(() {
      _exportMessage = switch (outcome) {
        SyncActionOutcome.done => syncExportDone(widget.group.title),
        SyncActionOutcome.failed => kSyncExportFailed,
        SyncActionOutcome.ignored => null,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final isPhoto = widget.job.type == JobType.photo;
    final alsoText = widget.dependents.isEmpty
        ? null
        : syncDiscardAlsoBody(syncDescribeJobs(widget.dependents));
    return AlertDialog(
      title: const Text(kSyncDiscardTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            syncDiscardBody(
              jobTitle: widget.jobTitle,
              groupTitle: widget.group.title,
            ),
          ),
          if (alsoText != null) ...[
            const SizedBox(height: GustaguaSpacing.sm),
            Text(alsoText),
          ],
          const SizedBox(height: GustaguaSpacing.sm),
          Text(isPhoto ? kSyncDiscardPhotoNote : kSyncDiscardIrreversible),
          if (_exportMessage != null) ...[
            const SizedBox(height: GustaguaSpacing.sm),
            Semantics(liveRegion: true, child: Text(_exportMessage!)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _exporting ? null : _export,
          style: _dialogButtonStyle(context),
          child: Text(_exporting ? kSyncNowRunning : kSyncDiscardExportFirst),
        ),
        TextButton(
          // Mientras exporta, ni cancelar ni descartar: el trabajo está ocupado
          // y un «Descartar» confirmado ahora se perdería sin aviso.
          onPressed: _exporting ? null : () => Navigator.of(context).pop(false),
          style: _dialogButtonStyle(context),
          child: const Text(kSyncDiscardCancel),
        ),
        FilledButton(
          onPressed: _exporting ? null : () => Navigator.of(context).pop(true),
          style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          child: const Text(kSyncDiscardConfirm),
        ),
      ],
    );
  }
}

/// Estado vacío o de error de la pantalla. Reemplaza al `EmptyState` de
/// `gustagua_ui`, cuyo subtítulo gris (4,0:1 en tema claro) no llega a AA.
/// (Provisorio: lib-ui#6 corrige el tema y después se vuelve a `EmptyState`.)
class _StateMessage extends StatelessWidget {
  const _StateMessage({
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
