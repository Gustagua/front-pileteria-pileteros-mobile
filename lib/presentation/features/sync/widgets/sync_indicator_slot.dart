// lib/presentation/features/sync/widgets/sync_indicator_slot.dart
//
// El lugar del indicador global en una pantalla (SYNC-32, mobile#73). La
// pantalla puede construirse antes de que el motor termine de arrancar o antes
// de que haya sesión: el lugar no muestra nada hasta que hay estado de la cola
// que mostrar, lo busca cada segundo y se detiene al encontrarlo. Al tocarlo se
// abre «Sincronización».

import 'dart:async';

import 'package:flutter/material.dart';

import '../viewmodels/sync_status_controller.dart';
import 'sync_indicator.dart';

class SyncIndicatorSlot extends StatefulWidget {
  const SyncIndicatorSlot({
    super.key,
    required this.resolve,
    required this.onTap,
    this.retryEvery = const Duration(seconds: 1),
  });

  /// El estado de la cola, o `null` si todavía no hay (`sl.syncStatus`).
  final SyncStatusController? Function() resolve;

  /// Qué hacer al tocarlo (abrir «Sincronización»).
  final VoidCallback onTap;

  final Duration retryEvery;

  @override
  State<SyncIndicatorSlot> createState() => _SyncIndicatorSlotState();
}

class _SyncIndicatorSlotState extends State<SyncIndicatorSlot> {
  SyncStatusController? _controller;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _controller = _safeResolve();
    if (_controller == null) {
      _retry = Timer.periodic(widget.retryEvery, (_) {
        final found = _safeResolve();
        if (found == null || !mounted) return;
        _retry?.cancel();
        _retry = null;
        setState(() => _controller = found);
      });
    }
  }

  /// Un error al armar el estado no rompe la pantalla que lo aloja.
  SyncStatusController? _safeResolve() {
    try {
      return widget.resolve();
    } on Object {
      return null;
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return SyncIndicator(controller: controller, onTap: widget.onTap);
  }
}
