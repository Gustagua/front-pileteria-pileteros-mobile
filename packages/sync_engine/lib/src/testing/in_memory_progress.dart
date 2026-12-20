import 'dart:async';

import '../model/progress.dart';
import '../ports/progress_port.dart';

/// [SyncProgressPort] en memoria, para tests y para correr la pantalla sin
/// motor.
final class InMemorySyncProgress implements SyncProgressPort {
  SyncProgress? _latest;
  bool _disposed = false;
  final List<MultiStreamController<SyncProgress>> _listeners = [];

  /// Todo lo publicado y emitido, en orden: para que un test lo revise.
  final List<SyncProgress> published = [];

  @override
  SyncProgress? get latest => _latest;

  @override
  Stream<SyncProgress> get updates => Stream<SyncProgress>.multi(
        (controller) {
          if (_disposed) {
            controller.close();
            return;
          }
          _listeners.add(controller);
          final last = _latest;
          if (last != null) controller.add(last);
          controller.onCancel = () => _listeners.remove(controller);
        },
        isBroadcast: true,
      );

  @override
  void publish(SyncProgress progress) {
    if (_disposed || progress == _latest) return;
    _latest = progress;
    published.add(progress);
    for (final listener in List.of(_listeners)) {
      listener.add(progress);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final listener in List.of(_listeners)) {
      listener.close();
    }
    _listeners.clear();
  }
}
