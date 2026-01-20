/// Abstracción para verificación de conectividad.
abstract interface class ConnectivityPort {
  /// True si hay conexión a internet.
  Future<bool> get isConnected;

  /// Stream de cambios de conectividad.
  Stream<bool> watchConnectivity();
}
