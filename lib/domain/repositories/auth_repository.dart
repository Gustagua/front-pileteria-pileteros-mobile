import 'package:gustagua_core/gustagua_core.dart';

import '../core/result.dart';

/// Datos del usuario autenticado.
class AuthUser {
  const AuthUser({
    required this.id,
    required this.email,
    required this.profile,
    required this.roles,
    required this.cuentasAsignadas,
  });

  final String id;
  final String email;
  final WorkerProfile profile;
  final List<Role> roles;
  final List<String> cuentasAsignadas;

  /// True si tiene el rol de piletero.
  bool get isPiletero => roles.any((r) => r.nombre == 'piletero');

  /// True si tiene el rol de supervisor.
  bool get isSupervisor => roles.any((r) => r.nombre == 'supervisor');

  /// Nombre completo del usuario.
  String get nombreCompleto => profile.nombreCompleto;
}

/// Interfaz para autenticación y sesión.
abstract interface class AuthRepository {
  // ══════════════════════════════════════════════════════════════════════════
  // SESIÓN
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene el usuario actual si está autenticado.
  Future<Result<AuthUser?, Failure>> getCurrentUser();

  /// ID del usuario actual (sync, para uso interno).
  /// Retorna null si no hay sesión activa.
  String? get currentUserId;

  /// True si hay una sesión activa.
  Future<bool> isAuthenticated();

  /// Stream legacy de cambios de auth. Emite [AuthUser?] (null = signedOut).
  ///
  /// Mantenido para consumidores existentes durante la transición. Para UI
  /// nueva, preferir [watchSyncState] que distingue [AuthState.unsynced]
  /// (modo offline-first) de [AuthState.signedOut] (re-login forzado).
  Stream<AuthUser?> watchAuthState();

  /// Stream de la máquina de estados de autenticación.
  ///
  /// - [AuthState.synced]: sesión Supabase válida.
  /// - [AuthState.unsynced]: sesión local OK pero refresh remoto fallando.
  ///   La UI debe mostrar banner persistente. Los reportes se siguen
  ///   encolando.
  /// - [AuthState.signedOut]: sesión revocada o logout explícito. Forzar
  ///   re-login.
  Stream<AuthState> watchSyncState();

  /// Estado actual (sincrono, para inicialización).
  AuthState get syncState;

  /// Razón del estado actual de autenticación.
  /// Útil para mostrar UI específica (ej: botón de re-login si workerTokenRevoked).
  AuthStateReason get syncStateReason;

  // ══════════════════════════════════════════════════════════════════════════
  // AUTH
  // ══════════════════════════════════════════════════════════════════════════

  /// Inicia sesión con email y contraseña.
  Future<Result<AuthUser, Failure>> signInWithEmail({
    required String email,
    required String password,
  });

  /// Ingreso con contraseña sin contra el servidor (mobile#146): deja
  /// identificado al dueño de la sesión guardada o, si el teléfono la perdió, a
  /// quien activó el desbloqueo con [email]. Desde ahí el ingreso, la salida y
  /// los borradores se cargan a su nombre; el envío espera a tener sesión.
  ///
  /// `false`: no se sabe de quién es, tiene que decidir el servidor.
  Future<bool> adoptOfflineOwner(String email);

  /// Cierra la sesión actual.
  Future<Result<void, Failure>> signOut();

  /// Solicita reset de contraseña.
  Future<Result<void, Failure>> resetPassword(String email);

  /// Cambia la contraseña del usuario actual.
  Future<Result<void, Failure>> changePassword({
    required String currentPassword,
    required String newPassword,
  });

  // ══════════════════════════════════════════════════════════════════════════
  // TOKEN
  // ══════════════════════════════════════════════════════════════════════════

  /// Refresca el token de autenticación.
  Future<Result<void, Failure>> refreshToken();

  /// Refresca silenciosamente. A diferencia de [refreshToken] no falla
  /// el resultado por errores de red — devuelve true si recuperó sesión,
  /// false si quedó en estado [AuthState.unsynced].
  ///
  /// Usado por el banner persistente "Sin sincronización" para reintentar.
  Future<bool> refreshSilently();

  /// Obtiene el token actual (para requests manuales).
  Future<String?> getAccessToken();

  /// Asegura que el SDK de Supabase tenga una sesión válida para API calls.
  ///
  /// Retorna true si hay sesión válida (o se recuperó exitosamente).
  /// Retorna false si no se pudo recuperar (el caller debe omitir sync).
  /// No afecta isAuthenticated() para modo LUS/offline.
  Future<bool> ensureValidSdkSession();

  /// Empieza a escuchar la sesión del SDK (renovación y pérdida de sesión).
  ///
  /// Pasa a «sin sincronizar» o «sincronizado» según lo que avise el SDK, sin
  /// copiar los tokens a ningún otro lado (los renueva solo el SDK). Debe
  /// llamarse después del login exitoso.
  void startTokenSync();
}
