import 'dart:async';

import '../ports/trigger_port.dart';

/// [SyncTriggerPort] en memoria, para tests. [fired] guarda todo lo disparado.
final class InMemorySyncTriggers implements SyncTriggerPort {
  final StreamController<SyncTriggerReason> _controller =
      StreamController.broadcast();
  bool _disposed = false;

  /// Todo lo disparado, en orden (haya habido oyentes o no).
  final List<SyncTriggerReason> fired = [];

  @override
  Stream<SyncTriggerReason> get triggers => _controller.stream;

  @override
  void fire(SyncTriggerReason reason) {
    if (_disposed) return;
    fired.add(reason);
    _controller.add(reason);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _controller.close();
  }
}
