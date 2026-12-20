/// De qué tipo es la red por la que el teléfono sale hoy.
enum NetworkKind {
  /// Sin red.
  none,

  /// Wi-Fi.
  wifi,

  /// Datos móviles.
  mobile,

  /// Otra red con salida (cable, Bluetooth, satélite, una VPN sola).
  other;

  /// Hay alguna red. **No** garantiza que llegue a Internet: es un disparador,
  /// no una verdad. Que un envío salga es lo que lo confirma.
  bool get isOnline => this != none;
}

/// Qué red hay. Lo mira el motor para saber si conviene intentar, y la
/// preferencia «Subir fotos solo con Wi-Fi» para decidir qué carril sale.
///
/// Falta de red no es falta de sesión: que este puerto diga [NetworkKind.none]
/// nunca cierra la sesión ni da un trabajo por perdido (D-30).
///
/// Reglas del contrato:
/// - [check] lee la red de ese momento y la recuerda. La primera lectura no es
///   un cambio: no se avisa por [changes].
/// - [changes] es un stream broadcast que avisa cada vez que el tipo cambia
///   respecto de lo último leído (de `none` a Wi-Fi, de datos móviles a Wi-Fi,
///   de Wi-Fi a `none`) y no repite el valor actual.
abstract interface class ConnectivityPort {
  /// La red de ahora.
  Future<NetworkKind> check();

  /// Cambios de tipo de red.
  Stream<NetworkKind> get changes;
}
