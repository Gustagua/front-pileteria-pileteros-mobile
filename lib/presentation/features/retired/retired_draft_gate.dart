import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/services/report_draft_service.dart';
import '../../../data/services/retired_drafts.dart';
import 'retired_draft_view.dart';

/// Delante del formulario de una piscina: si su borrador nombra algo dado de
/// baja (mobile#146), se muestra con su aviso en vez del formulario. También si
/// se da de baja con el formulario abierto.
class RetiredDraftGate extends StatefulWidget {
  const RetiredDraftGate({
    super.key,
    required this.drafts,
    required this.draftService,
    required this.piscinaId,
    required this.child,
  });

  final RetiredDrafts? drafts;
  final ReportDraftService draftService;
  final String piscinaId;
  final Widget child;

  @override
  State<RetiredDraftGate> createState() => _RetiredDraftGateState();
}

class _RetiredDraftGateState extends State<RetiredDraftGate> {
  StreamSubscription<void>? _changes;

  /// El borrador que se está mostrando con su aviso.
  String? _shownKey;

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

  @override
  Widget build(BuildContext context) {
    final drafts = widget.drafts;
    if (drafts == null) return widget.child;
    final draft = widget.draftService.getDraft(widget.piscinaId);
    // Con el aviso a la vista, que el borrador desaparezca es que se está
    // descartando: no se pasa al formulario.
    if (draft != null) {
      _shownKey = drafts.retiredIn(draft).isEmpty ? null : draft.localId;
    }
    final shownKey = _shownKey;
    if (shownKey == null) return widget.child;
    return RetiredDraftView(
      drafts: drafts,
      draftKey: shownKey,
      onDiscarded: () => Navigator.of(context).pop(true),
    );
  }
}
