import 'dart:async';

import '../ports/connectivity.dart';
import '../ports/trigger_port.dart';

/// Une la conectividad con los disparadores: cuando aparece una red, avisa al
/// motor con [SyncTriggerReason.networkRestored].
///
/// Avisa cuando:
/// - se recupera la red (de `none` a cualquier red);
/// - cambia el tipo de red con red de por medio (de datos móviles a Wi-Fi):
///   con «Subir fotos solo con Wi-Fi», eso libera el carril de fotos.
///
/// No avisa cuando la red se cae, ni al arrancar (arrancar es
/// [SyncTriggerReason.appStarted]). El motor agrupa los avisos seguidos y
/// decide qué sale con la red que hay.
final class NetworkTriggerBridge {
  NetworkTriggerBridge({
    required ConnectivityPort connectivity,
    required SyncTriggerPort triggers,
  }) : _connectivity = connectivity,
       _triggers = triggers;

  final ConnectivityPort _connectivity;
  final SyncTriggerPort _triggers;
  StreamSubscription<NetworkKind>? _subscription;

  /// Empieza a escuchar. Lee la red una vez para tener con qué comparar (esa
  /// lectura no dispara nada). Llamarlo dos veces no hace nada.
  Future<void> start() async {
    if (_subscription != null) return;
    _subscription = _connectivity.changes.listen((kind) {
      if (kind.isOnline) _triggers.fire(SyncTriggerReason.networkRestored);
    });
    await _connectivity.check();
  }

  /// Deja de escuchar.
  Future<void> dispose() async {
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
  }
}
