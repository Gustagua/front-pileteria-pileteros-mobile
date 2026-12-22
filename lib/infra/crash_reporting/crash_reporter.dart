/// Puerto del reporte de errores y caídas (G-19).
///
/// El resto de la app nunca habla con el SDK del proveedor: solo con este
/// puerto. Así el proveedor se puede cambiar sin tocar el código de negocio y
/// los tests no necesitan red.
///
/// Reglas de datos (Decisión de Cristian, 18/12/2026): el reporte lleva el ID
/// real de la cuenta, la versión de la app y la del sistema. **Nunca** correo,
/// nombre ni ubicación.
abstract interface class CrashReporter {
  /// True si hay un proveedor activo (hay DSN y el SDK arrancó).
  bool get isEnabled;

  /// Reporta un error. Si [exception] es null se reporta solo [message].
  ///
  /// Nunca lanza: reportar un error no puede causar otro.
  void captureError(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  });

  /// Registra una medición (no un error): un evento informativo con el dato
  /// que se quiere medir en [ctx] (SYNC-34). Es un evento más del proveedor:
  /// quien lo use agrupa varias muestras en una sola llamada.
  ///
  /// Nunca lanza. El contexto pasa por la misma limpieza de datos personales
  /// que los errores.
  void captureMeasurement(String name, {Map<String, dynamic>? ctx});

  /// Asocia los próximos reportes al usuario con este ID de cuenta.
  void identifyUser(String userId);

  /// Quita al usuario de los próximos reportes (al cerrar sesión).
  void clearUser();
}

/// Reporter que no hace nada: es el de los tests y el de las compilaciones
/// sin DSN (la app no reporta y no falla).
class NoopCrashReporter implements CrashReporter {
  const NoopCrashReporter();

  @override
  bool get isEnabled => false;

  @override
  void captureError(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {}

  @override
  void captureMeasurement(String name, {Map<String, dynamic>? ctx}) {}

  @override
  void identifyUser(String userId) {}

  @override
  void clearUser() {}
}
