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
    final draft = widget.draftService.getDraft(widget.piscinaId);
    if (drafts == null || draft == null || drafts.retiredIn(draft).isEmpty) {
      return widget.child;
    }
    return RetiredDraftView(
      drafts: drafts,
      draftKey: draft.localId,
      onDiscarded: () => Navigator.of(context).pop(true),
    );
  }
}
