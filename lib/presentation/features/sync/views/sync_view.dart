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

import '../../../widgets/keep_screen_on.dart';
import '../sync_overview.dart';
import '../sync_texts.dart';
import '../viewmodels/sync_status_controller.dart';
import '../widgets/sync_indicator.dart';
import '../widgets/sync_discard_dialog.dart';
import '../widgets/sync_job_cards.dart';
import '../widgets/sync_header_widgets.dart';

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
      case SyncActionOutcome.done || SyncActionOutcome.doneOriginalStays:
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
    final jobTitle = job.type == JobType.photo ? syncJobLabel(group, job) : null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => SyncDiscardDialog(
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
      done: outcome == SyncActionOutcome.doneOriginalStays
          ? kSyncDiscardOriginalStays
          : syncDiscardDone(jobTitle: jobTitle, groupTitle: group.title),
      failed: kSyncDiscardFailed,
    );
  }

  @override
  Widget build(BuildContext context) {
    // La pantalla no se apaga mientras el piletero la mira (M-38b): en iOS la
    // subida solo corre con la app a la vista.
    return KeepScreenOn(
      child: Scaffold(
        appBar: AppBar(title: const Text(kSyncScreenTitle)),
        body: ListenableBuilder(
          listenable: _c,
          builder: (context, _) => _buildBody(context),
        ),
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
                child: SyncStateMessage(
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
          SyncHeaderCard(controller: _c, overview: overview, onSyncNow: _syncNow),
      if (_c.isListStale) (_) => const SyncInfoBanner(text: kSyncStaleBanner),
      if (overview.progress.phase == SyncPhase.needsSession)
        (_) => const SyncInfoBanner(text: kSyncNeedsSession, isError: true),
      if (overview.progress.photosWaitForWifi)
        (_) => SyncInfoBanner(
          text: syncPhotosWaitForWifiText(overview.progress.pendingBytes),
        ),
      if (overview.isEmpty)
        (_) => const SyncStateMessage(
          icon: Icons.cloud_done_outlined,
          title: kSyncEmptyTitle,
          subtitle: kSyncEmptyBody,
        ),
      if (overview.attention.isNotEmpty) ...[
        (_) => const SyncSectionTitle(kSyncAttentionSection),
        for (final group in overview.attention)
          (_) => SyncAttentionCard(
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
        (_) => const SyncSectionTitle(kSyncPendingSection),
        for (final group in overview.pending)
          (_) => SyncPendingCard(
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

// ---------------------------------------------------------------------------
