import 'dart:async';

import '../ports/connectivity.dart';

/// [ConnectivityPort] de tests: el test decide qué red hay.
final class FakeConnectivity implements ConnectivityPort {
  FakeConnectivity([NetworkKind initial = NetworkKind.wifi]) : _kind = initial;

  NetworkKind _kind;
  final StreamController<NetworkKind> _changes = StreamController.broadcast();

  /// La red de ahora, sin esperar.
  NetworkKind get kind => _kind;

  @override
  Future<NetworkKind> check() async => _kind;

  @override
  Stream<NetworkKind> get changes => _changes.stream;

  /// Cambia de red y avisa, salvo que no cambie nada.
  void setKind(NetworkKind kind) {
    if (kind == _kind) return;
    _kind = kind;
    _changes.add(kind);
  }

  void dispose() => _changes.close();
}
