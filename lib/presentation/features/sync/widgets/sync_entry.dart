// lib/presentation/features/sync/widgets/sync_entry.dart
//
// La entrada a la pantalla «Sincronización» dentro de Configuración → «Cola de
// Envío» (SYNC-32, mobile#73): el indicador del estado real del envío; al
// tocarlo abre la pantalla. Sin estado todavía (motor sin arrancar o sin
// sesión) queda un renglón «Sincronización» que, al tocarlo, abre igual (y la
// apertura avisa que todavía no se puede).

import 'package:flutter/material.dart';

import '../sync_texts.dart';
import '../viewmodels/sync_status_controller.dart';
import 'sync_indicator.dart';

class SyncEntry extends StatelessWidget {
  const SyncEntry({super.key, required this.controller, required this.onOpen});

  /// El estado de la cola, o `null` si todavía no hay.
  final SyncStatusController? controller;

  /// Abre la pantalla «Sincronización».
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    if (controller == null) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.sync),
        title: const Text(kSyncScreenTitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onOpen,
      );
    }
    return SyncIndicator(controller: controller, onTap: onOpen);
  }
}
