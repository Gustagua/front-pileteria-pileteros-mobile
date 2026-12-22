// lib/application/usecases/auth/resolve_login_use_case.dart

/// Cómo se resuelve un ingreso con contraseña.
enum LoginRoute {
  /// Contra el servidor: es el primero o lo guardado no coincide.
  online,

  /// Con los datos del teléfono, sin esperar al servidor.
  local,

  /// La contraseña no coincide y no hay conexión para preguntarle al servidor.
  wrongPassword,
}

/// Decide si el ingreso va contra los datos de desbloqueo del teléfono (LUS) o
/// contra el servidor.
///
/// Que no coincidan no alcanza para rechazar: pueden ser de una contraseña
/// anterior o de otra cuenta (las versiones anteriores, en Android, no los
/// borraban al cerrar sesión, mobile#139). Con conexión decide el servidor.
class ResolveLoginUseCase {
  const ResolveLoginUseCase({
    required this.isProvisioned,
    required this.verify,
    required this.isOffline,
  });

  final bool isProvisioned;
  final Future<bool> Function(String password) verify;
  final Future<bool> Function() isOffline;

  Future<LoginRoute> call(String password) async {
    if (!isProvisioned) return LoginRoute.online;
    if (await verify(password)) return LoginRoute.local;
    return await isOffline() ? LoginRoute.wrongPassword : LoginRoute.online;
  }
}
