// lib/presentation/features/sync/open_sync_screen.dart
//
// Abre la pantalla «Sincronización» con el estado de la cola del usuario de la
// sesión (SYNC-32, mobile#73). La usan Home, Configuración, las listas y el
// aviso de cierre de sesión.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/service_locator.dart';
import 'sync_texts.dart';
import 'viewmodels/sync_status_controller.dart';
import 'views/sync_view.dart';

/// El estado de la cola del usuario de la sesión, o `null` si todavía no hay
/// (sin sesión, motor sin arrancar o servicios sin armar): una pantalla que lo
/// pide se muestra igual, sin el estado.
SyncStatusController? safeSyncStatus() {
  try {
    return sl.syncStatus;
  } on Object {
    return null;
  }
}

/// Abre la pantalla. Si todavía no se puede (sin sesión o con el motor sin
/// arrancar) lo dice en vez de no hacer nada; devuelve `false` en ese caso.
bool openSyncScreen(BuildContext context) {
  final controller = safeSyncStatus();
  if (controller == null) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text(kSyncUnavailable)));
    return false;
  }
  unawaited(SyncView.open(context, controller));
  return true;
}
