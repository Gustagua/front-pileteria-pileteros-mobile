/// Quién es el usuario actual. Solo se envían los trabajos de su dueño.
///
/// El motor no inicia ni renueva sesiones (nunca llama a `setSession` ni a
/// `refreshSession`): de eso se ocupa el SDK. Solo mira.
abstract interface class SessionPort {
  /// El id del usuario con sesión, o `null` si no hay sesión.
  String? get currentUserId;

  /// Avisa cada vez que cambia el usuario (inicio de sesión, cierre, otro
  /// usuario). Es un stream broadcast y no repite el valor actual.
  Stream<String?> get changes;
}
