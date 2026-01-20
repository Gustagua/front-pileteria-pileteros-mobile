import '../../../domain/core/result.dart';
import '../../../domain/repositories/auth_repository.dart';

/// Use case para iniciar sesión.
class SignInUseCase {
  SignInUseCase(this._authRepository);

  final AuthRepository _authRepository;

  /// Ejecuta el inicio de sesión.
  ///
  /// Valida credenciales, autentica con Supabase y guarda la sesión localmente.
  Future<Result<AuthUser, Failure>> call({
    required String email,
    required String password,
  }) async {
    // Validaciones básicas
    if (email.isEmpty) {
      return Result.failure(const ValidationFailure(message: 'Email es requerido'));
    }
    if (password.isEmpty) {
      return Result.failure(const ValidationFailure(message: 'Contraseña es requerida'));
    }

    return _authRepository.signInWithEmail(email: email, password: password);
  }
}

/// Use case para cerrar sesión.
class SignOutUseCase {
  SignOutUseCase(this._authRepository);

  final AuthRepository _authRepository;

  /// Ejecuta el cierre de sesión.
  ///
  /// Limpia la sesión local y remota.
  Future<Result<void, Failure>> call() {
    return _authRepository.signOut();
  }
}

/// Use case para obtener el usuario actual.
class GetCurrentUserUseCase {
  GetCurrentUserUseCase(this._authRepository);

  final AuthRepository _authRepository;

  /// Obtiene el usuario autenticado actual.
  Future<Result<AuthUser?, Failure>> call() {
    return _authRepository.getCurrentUser();
  }
}

/// Use case para verificar si hay sesión activa.
class IsAuthenticatedUseCase {
  IsAuthenticatedUseCase(this._authRepository);

  final AuthRepository _authRepository;

  /// Verifica si hay una sesión activa.
  Future<bool> call() {
    return _authRepository.isAuthenticated();
  }
}

/// Use case para observar cambios en el estado de autenticación.
class WatchAuthStateUseCase {
  WatchAuthStateUseCase(this._authRepository);

  final AuthRepository _authRepository;

  /// Stream de cambios en el usuario autenticado.
  Stream<AuthUser?> call() {
    return _authRepository.watchAuthState();
  }
}
