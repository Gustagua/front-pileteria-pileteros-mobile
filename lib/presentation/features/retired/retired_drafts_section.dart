import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/services/retired_drafts.dart';
import 'retired_draft_view.dart';
import 'retired_texts.dart';

/// Arriba de la lista de hoteles: los borradores que nombran algo dado de baja
/// (mobile#146). La piscina o el hotel ya no se ofrecen para trabajo nuevo, así
/// que desde acá se abre el borrador. Sin ninguno, no ocupa lugar.
class RetiredDraftsSection extends StatefulWidget {
  const RetiredDraftsSection({super.key, required this.drafts});

  final RetiredDrafts? drafts;

  @override
  State<RetiredDraftsSection> createState() => _RetiredDraftsSectionState();
}

class _RetiredDraftsSectionState extends State<RetiredDraftsSection> {
  StreamSubscription<void>? _changes;
  bool _isOpening = false;

  @override
  void initState() {
    super.initState();
    _changes = widget.drafts?.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  Future<void> _open(String draftKey) async {
    if (_isOpening) return;
    _isOpening = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<bool>(
          builder: (_) =>
              RetiredDraftView(drafts: widget.drafts!, draftKey: draftKey),
        ),
      );
    } finally {
      _isOpening = false;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.drafts?.list() ?? const <RetiredDraft>[];
    if (list.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return ConstrainedBox(
      // Con muchos, la lista de hoteles sigue a la vista.
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.4,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        children: [
          for (final entry in list)
            Card(
              color: theme.colorScheme.errorContainer,
              child: ListTile(
                textColor: theme.colorScheme.onErrorContainer,
                iconColor: theme.colorScheme.onErrorContainer,
                leading: const Icon(Icons.error_outline),
                title: Text(entry.retired.map(retiredMessage).join('\n')),
                subtitle: Text(_subtitle(entry)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(entry.draft.localId),
              ),
            ),
        ],
      ),
    );
  }

  String _subtitle(RetiredDraft entry) {
    final date = entry.draft.fechaVisita;
    String two(int n) => n.toString().padLeft(2, '0');
    return 'Borrador del ${two(date.day)}/${two(date.month)}';
  }
}
