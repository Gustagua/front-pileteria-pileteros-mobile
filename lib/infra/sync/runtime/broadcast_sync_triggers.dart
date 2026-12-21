// lib/infra/sync/runtime/broadcast_sync_triggers.dart
//
// Los disparadores reales del motor nuevo (SYNC-22, mobile#65): el ciclo de
// vida de la app, la conectividad, la sesión y el código que encola llaman
// `fire`; el motor escucha `triggers`. El doble en memoria del paquete vive en
// `testing.dart` (trae `package:test`) y no se puede usar desde `lib/`.

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';

/// [SyncTriggerPort] sobre un `StreamController` broadcast.
///
/// Cumple el contrato del puerto: no reproduce lo disparado antes de
/// suscribirse, entrega cada disparo a todos los oyentes en orden, disparar sin
/// oyentes no falla y, después de [dispose], no se emite nada más.
final class BroadcastSyncTriggers implements SyncTriggerPort {
  final StreamController<SyncTriggerReason> _controller =
      StreamController<SyncTriggerReason>.broadcast();
  bool _disposed = false;

  @override
  Stream<SyncTriggerReason> get triggers => _controller.stream;

  @override
  void fire(SyncTriggerReason reason) {
    if (_disposed) return;
    _controller.add(reason);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_controller.close());
  }
}
