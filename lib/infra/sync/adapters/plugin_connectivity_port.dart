// lib/infra/sync/adapters/plugin_connectivity_port.dart
//
// Adaptador de conectividad del motor nuevo (SYNC-22, mobile#64): informa si
// hay red y de qué tipo. Lo usa la preferencia «Subir fotos solo con Wi-Fi»
// (mobile#40).
//
// Es un DISPARADOR, no una verdad: «conectado» no garantiza Internet (portal
// cautivo, señal sin datos). Que un envío salga es lo que lo confirma.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:sync_engine/sync_engine.dart';

/// [ConnectivityPort] sobre `connectivity_plus`.
///
/// Recibe las dos funciones del plugin en vez del plugin, así se prueba sin
/// plataforma; [PluginConnectivityPort.fromPlugin] las arma con el real.
final class PluginConnectivityPort implements ConnectivityPort {
  PluginConnectivityPort({
    required Future<List<ConnectivityResult>> Function() read,
    required Stream<List<ConnectivityResult>> onChanged,
  }) : _read = read {
    _subscription = onChanged.listen(
      (results) => _apply(kindOf(results)),
      // Un error del plugin no cambia lo último que se supo.
      onError: (Object _) {},
    );
  }

  factory PluginConnectivityPort.fromPlugin([Connectivity? plugin]) {
    final connectivity = plugin ?? Connectivity();
    return PluginConnectivityPort(
      read: connectivity.checkConnectivity,
      onChanged: connectivity.onConnectivityChanged,
    );
  }

  final Future<List<ConnectivityResult>> Function() _read;
  final StreamController<NetworkKind> _changes = StreamController.broadcast();
  late final StreamSubscription<List<ConnectivityResult>> _subscription;
  NetworkKind? _last;

  /// Cuántas veces se supo algo nuevo por el stream: una lectura que arrancó
  /// antes de un aviso y termina después trae un dato viejo, y se descarta.
  int _generation = 0;
  bool _disposed = false;

  @override
  Stream<NetworkKind> get changes => _changes.stream;

  @override
  Future<NetworkKind> check() async {
    final started = _generation;
    final kind = kindOf(await _read());
    if (started != _generation) return _last ?? kind;
    _apply(kind, fromStream: false);
    return kind;
  }

  void _apply(NetworkKind kind, {bool fromStream = true}) {
    if (fromStream) _generation++;
    final previous = _last;
    _last = kind;
    // La primera lectura no es un cambio (contrato del puerto).
    if (previous == null || previous == kind || _disposed) return;
    _changes.add(kind);
  }

  /// Resume lo que informa el plugin (puede dar varias redes a la vez) en un
  /// tipo. Gana la que el sistema usa de preferencia: Wi-Fi, después cable,
  /// después datos móviles. Una VPN no es una red: viaja sobre otra, y sola
  /// cuenta como [NetworkKind.other].
  static NetworkKind kindOf(List<ConnectivityResult> results) {
    final real = results
        .where(
          (r) => r != ConnectivityResult.none && r != ConnectivityResult.vpn,
        )
        .toSet();
    if (real.contains(ConnectivityResult.wifi)) return NetworkKind.wifi;
    if (real.contains(ConnectivityResult.ethernet)) return NetworkKind.other;
    if (real.contains(ConnectivityResult.mobile)) return NetworkKind.mobile;
    if (real.isNotEmpty) return NetworkKind.other;
    if (results.contains(ConnectivityResult.vpn)) return NetworkKind.other;
    return NetworkKind.none;
  }

  /// Deja de escuchar al plugin y cierra [changes].
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _subscription.cancel();
    await _changes.close();
  }
}
