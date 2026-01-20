import 'package:gustagua_core/gustagua_core.dart';

/// DataSource remoto para autenticación (Supabase Auth).
abstract interface class AuthRemoteDataSource {
  /// Inicia sesión con email y contraseña.
  Future<AuthSession> signInWithEmail({
    required String email,
    required String password,
  });

  /// Cierra la sesión.
  Future<void> signOut();

  /// Solicita reset de contraseña.
  Future<void> resetPassword(String email);

  /// Cambia la contraseña.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  });

  /// Refresca el token.
  Future<AuthSession> refreshToken();

  /// Obtiene la sesión actual.
  Future<AuthSession?> getCurrentSession();

  /// Stream de cambios de sesión.
  Stream<AuthSession?> watchSession();

  /// Obtiene el perfil del worker.
  Future<WorkerProfile?> fetchWorkerProfile(String userId);

  /// Obtiene los roles del usuario.
  Future<List<Role>> fetchUserRoles(String userId);

  /// Obtiene las cuentas asignadas al usuario.
  Future<List<String>> fetchUserCuentas(String userId);
}

/// Datos de sesión de autenticación.
class AuthSession {
  const AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.userId,
    required this.email,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final String userId;
  final String email;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

/// DataSource local para auth (secure storage).
abstract interface class AuthLocalDataSource {
  /// Guarda la sesión.
  Future<void> saveSession(AuthSession session);

  /// Obtiene la sesión guardada.
  Future<AuthSession?> getSession();

  /// Elimina la sesión.
  Future<void> clearSession();

  /// Guarda el perfil del usuario.
  Future<void> saveProfile(WorkerProfile profile);

  /// Obtiene el perfil guardado.
  Future<WorkerProfile?> getProfile();

  /// Guarda los roles.
  Future<void> saveRoles(List<Role> roles);

  /// Obtiene los roles guardados.
  Future<List<Role>> getRoles();

  /// Guarda las cuentas asignadas.
  Future<void> saveCuentas(List<String> cuentaIds);

  /// Obtiene las cuentas guardadas.
  Future<List<String>> getCuentas();

  /// Limpia todos los datos de auth.
  Future<void> clearAll();
}
