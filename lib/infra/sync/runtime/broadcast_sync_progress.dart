// lib/infra/sync/runtime/broadcast_sync_progress.dart
//
// El aviso de avance real del motor nuevo (mobile#70): el motor publica, la
// notificación del servicio en primer plano (y, más adelante, la pantalla
// «Sincronización») leen. El doble en memoria del paquete vive en
// `testing.dart` (trae `package:test`) y no se puede usar desde `lib/`.

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';

/// [SyncProgressPort] sobre un `StreamController` broadcast.
///
/// Cumple el contrato del puerto: cualquier cantidad de lectores, el último
/// aviso llega primero a quien se suscribe tarde, un aviso igual al anterior no
/// se repite y, después de [dispose], no se emite nada más.
final class BroadcastSyncProgress implements SyncProgressPort {
  final StreamController<SyncProgress> _controller =
      StreamController<SyncProgress>.broadcast();
  SyncProgress? _latest;
  bool _disposed = false;

  @override
  SyncProgress? get latest => _latest;

  @override
  Stream<SyncProgress> get updates => Stream<SyncProgress>.multi((listener) {
    if (_disposed) {
      unawaited(listener.close());
      return;
    }
    final last = _latest;
    if (last != null) listener.add(last);
    final sub = _controller.stream.listen(
      listener.add,
      onError: listener.addError,
      onDone: listener.close,
    );
    listener.onCancel = sub.cancel;
  }, isBroadcast: true);

  @override
  void publish(SyncProgress progress) {
    if (_disposed || progress == _latest) return;
    _latest = progress;
    _controller.add(progress);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_controller.close());
  }
}
