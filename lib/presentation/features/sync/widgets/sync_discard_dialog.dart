import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';
import '../sync_overview.dart';
import '../sync_texts.dart';
import '../viewmodels/sync_status_controller.dart';

/// Confirmación de «Descartar»: avisa qué más se descarta con el trabajo, no se
/// puede deshacer y ofrece exportar antes.
class SyncDiscardDialog extends StatefulWidget {
  const SyncDiscardDialog({
    super.key,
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
  State<SyncDiscardDialog> createState() => SyncDiscardDialogState();
}

class SyncDiscardDialogState extends State<SyncDiscardDialog> {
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
        SyncActionOutcome.done || SyncActionOutcome.doneOriginalStays =>
          syncExportDone(widget.group.title),
        SyncActionOutcome.failed => kSyncExportFailed,
        SyncActionOutcome.ignored => null,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    // La nota de la foto habla de la constancia y de sacarla de nuevo: no va
    // para una que el servidor ya había descartado.
    final isPhoto =
        widget.job.type == JobType.photo &&
        widget.job.lastError?.code != discardedPhotoCode;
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

/// Botones de texto del diálogo. Con el color del tema (turquesa) sobre el
/// fondo del diálogo el contraste es de 3,7:1; con el color del texto, AA.
/// (Provisorio: lib-ui#6 corrige el tema y después se saca esto.)
ButtonStyle _dialogButtonStyle(BuildContext context) => TextButton.styleFrom(
  minimumSize: const Size(48, 48),
  foregroundColor: Theme.of(context).colorScheme.onSurface,
);
