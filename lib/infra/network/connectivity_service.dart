import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';

/// Tipo de conexión de red.
enum ConnectionType {
  none,
  wifi,
  mobile,
  other,
}

/// Estado de conectividad.
class ConnectivityState {
  const ConnectivityState({
    required this.type,
    required this.isOnline,
  });

  final ConnectionType type;
  final bool isOnline;

  bool get isWifi => type == ConnectionType.wifi;
  bool get isMobile => type == ConnectionType.mobile;
}

/// Servicio de monitoreo de conectividad.
class ConnectivityService {
  ConnectivityService() {
    _init();
  }

  final Connectivity _connectivity = Connectivity();
  final _stateController = StreamController<ConnectivityState>.broadcast();

  ConnectivityState _currentState = const ConnectivityState(
    type: ConnectionType.none,
    isOnline: false,
  );

  StreamSubscription<List<ConnectivityResult>>? _subscription;

  void _init() {
    _subscription = _connectivity.onConnectivityChanged.listen(_handleChange);
    // Verificar estado inicial
    _checkInitialState();
  }

  Future<void> _checkInitialState() async {
    final results = await _connectivity.checkConnectivity();
    _handleChange(results);
  }

  void _handleChange(List<ConnectivityResult> results) {
    final result = results.isNotEmpty ? results.first : ConnectivityResult.none;

    final type = switch (result) {
      ConnectivityResult.wifi => ConnectionType.wifi,
      ConnectivityResult.mobile => ConnectionType.mobile,
      ConnectivityResult.ethernet => ConnectionType.other,
      ConnectivityResult.vpn => ConnectionType.other,
      ConnectivityResult.bluetooth => ConnectionType.other,
      ConnectivityResult.other => ConnectionType.other,
      ConnectivityResult.none => ConnectionType.none,
    };

    _currentState = ConnectivityState(
      type: type,
      isOnline: type != ConnectionType.none,
    );

    _stateController.add(_currentState);
  }

  /// Estado actual de conectividad.
  ConnectivityState get currentState => _currentState;

  /// True si hay conexión a internet.
  bool get isOnline => _currentState.isOnline;

  /// True si está conectado por WiFi.
  bool get isWifi => _currentState.isWifi;

  /// Stream de cambios en conectividad.
  Stream<ConnectivityState> get stateChanges => _stateController.stream;

  /// Verifica conectividad de forma asíncrona.
  Future<ConnectivityState> checkConnectivity() async {
    final results = await _connectivity.checkConnectivity();
    _handleChange(results);
    return _currentState;
  }

  /// Libera recursos.
  void dispose() {
    _subscription?.cancel();
    _stateController.close();
  }
}
