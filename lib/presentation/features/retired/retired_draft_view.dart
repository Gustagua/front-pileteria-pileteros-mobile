import 'dart:io';

import 'package:flutter/material.dart';

import '../../../data/services/retired_drafts.dart';
import '../sync/sync_texts.dart';
import 'retired_texts.dart';

/// Un borrador que nombra algo dado de baja (mobile#146): se ven sus datos, sin
/// editarlos, con «Exportar» y «Descartar».
class RetiredDraftView extends StatefulWidget {
  const RetiredDraftView({
    super.key,
    required this.drafts,
    required this.draftKey,
    this.onDiscarded,
  });

  final RetiredDrafts drafts;
  final String draftKey;

  /// Por omisión se vuelve a la pantalla anterior.
  final VoidCallback? onDiscarded;

  @override
  State<RetiredDraftView> createState() => _RetiredDraftViewState();
}

class _RetiredDraftViewState extends State<RetiredDraftView> {
  late Future<RetiredDraftDetails?> _details;

  /// Una acción a la vez: un doble toque no exporta ni descarta dos veces.
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _details = widget.drafts.details(widget.draftKey);
  }

  Future<void> _run(Future<void> Function() action, String failure) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(failure)));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _export() =>
      _run(() => widget.drafts.export(widget.draftKey), kSyncExportFailed);

  Future<void> _discard() => _run(() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text(kSyncDiscardTitle),
        content: const Text(kSyncDiscardIrreversible),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text(kSyncDiscardCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text(kSyncDiscardConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // Se toman antes de esperar: la marca avisa que cambió antes de terminar de
    // escribirse, y la salida no puede depender de seguir en pantalla.
    final navigator = Navigator.of(context);
    final onDiscarded = widget.onDiscarded;
    await widget.drafts.discard(widget.draftKey);
    if (onDiscarded != null) {
      onDiscarded();
    } else if (mounted) {
      navigator.pop(true);
    }
  }, kSyncDiscardFailed);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text(kRetiredDraftTitle)),
      body: FutureBuilder<RetiredDraftDetails?>(
        future: _details,
        builder: (context, snapshot) {
          if (snapshot.hasError) return _message(kRetiredDraftLoadFailed);
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final details = snapshot.data;
          if (details == null) return _message(kRetiredDraftGone);
          return _content(context, details);
        },
      ),
    );
  }

  /// Debajo del título: el nombre y, de una pileta o un hotel, qué hacer.
  Widget? _noticeDetail(RetiredItem item, TextStyle style) {
    final lines = [item.name, retiredBody(item.kind)].nonNulls;
    if (lines.isEmpty) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final line in lines) Text(line, style: style)],
    );
  }

  Widget _message(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );

  Widget _content(BuildContext context, RetiredDraftDetails details) {
    final theme = Theme.of(context);
    final draft = details.draft;
    final date = draft.fechaVisita;
    String two(int n) => n.toString().padLeft(2, '0');
    const states = ['Muy malo', 'Malo', 'Regular', 'Bueno', 'Excelente'];
    final state = draft.estadoPiscina;
    final observation = draft.observacionGeneral;

    Widget section(String title, List<String> lines) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          for (final line in lines) Text(line),
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final item in details.retired)
          Card(
            color: theme.colorScheme.errorContainer,
            child: ListTile(
              leading: Icon(
                Icons.error_outline,
                color: theme.colorScheme.onErrorContainer,
              ),
              title: Text(
                retiredTitle(item.kind),
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
              subtitle: _noticeDetail(
                item,
                TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
            ),
          ),
        section('Datos', [
          if (details.cuentaName != null) 'Hotel: ${details.cuentaName}',
          if (details.piscinaName != null) 'Piscina: ${details.piscinaName}',
          'Fecha: ${two(date.day)}/${two(date.month)}/${date.year} '
              '${two(date.hour)}:${two(date.minute)}',
          if (state != null && state >= 0 && state < states.length)
            'Estado de la piscina: ${states[state]}',
        ]),
        if (details.mediciones.isNotEmpty)
          section('Mediciones', [
            for (final m in details.mediciones) '${m.name}: ${m.value}',
          ]),
        if (details.tareas.isNotEmpty) section('Tareas', details.tareas),
        if (details.productos.isNotEmpty)
          section('Productos', [
            for (final item in details.productos)
              '${item.name}: ${item.cantidad}',
          ]),
        if (observation != null && observation.isNotEmpty)
          section('Observaciones', [observation]),
        if (details.fotos.isNotEmpty) ...[
          section('Fotos (${details.fotos.length})', const []),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final path in details.fotos)
                Image.file(
                  File(path),
                  width: 96,
                  height: 96,
                  fit: BoxFit.cover,
                  cacheWidth: 288,
                  errorBuilder: (_, _, _) => const SizedBox(
                    width: 96,
                    height: 96,
                    child: Icon(Icons.broken_image_outlined),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _isBusy ? null : _export,
          child: const Text(kSyncExport),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _isBusy ? null : _discard,
          child: const Text(kSyncDiscard),
        ),
      ],
    );
  }
}
