import 'dart:async';
import 'sync_events.dart';

/// Bus de eventos de sincronización.
///
/// Singleton que permite emitir y escuchar eventos de sync
/// desde cualquier parte de la app (incluyendo isolates via ports).
///
/// Uso:
/// ```dart
/// // Escuchar eventos
/// SyncStateBus().stream.listen((event) {
///   if (event is ItemSucceeded) {
///     // Actualizar UI
///   }
/// });
///
/// // Emitir eventos
/// SyncStateBus().emit(ItemSucceeded('local-123'));
/// ```
class SyncStateBus {
  // Singleton
  static final SyncStateBus _instance = SyncStateBus._internal();
  factory SyncStateBus() => _instance;
  SyncStateBus._internal();

  final _controller = StreamController<SyncEvent>.broadcast();

  /// Stream de eventos de sincronización.
  Stream<SyncEvent> get stream => _controller.stream;

  /// Emite un evento al bus.
  void emit(SyncEvent event) {
    if (!_controller.isClosed) {
      _controller.add(event);
    }
  }

  /// Cierra el bus (llamar al cerrar la app).
  void dispose() {
    _controller.close();
  }
}
