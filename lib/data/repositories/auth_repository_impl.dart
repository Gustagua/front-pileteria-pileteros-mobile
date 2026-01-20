import 'dart:async';

import '../../domain/core/result.dart';
import '../../domain/repositories/auth_repository.dart';
import '../datasources/auth_datasource.dart';

/// Implementación de AuthRepository.
class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl({
    required AuthLocalDataSource localDataSource,
    AuthRemoteDataSource? remoteDataSource,
  })  : _localDataSource = localDataSource,
        _remoteDataSource = remoteDataSource;

  final AuthLocalDataSource _localDataSource;
  final AuthRemoteDataSource? _remoteDataSource;

  final _authStateController = StreamController<AuthUser?>.broadcast();

  @override
  Future<Result<AuthUser?, Failure>> getCurrentUser() async {
    try {
      final session = await _localDataSource.getSession();
      if (session == null) {
        return const Result.success(null);
      }

      // Verificar si el token está expirado
      if (session.isExpired) {
        // Intentar refrescar
        final refreshResult = await refreshToken();
        if (refreshResult.isFailure) {
          await _localDataSource.clearAll();
          _authStateController.add(null);
          return const Result.success(null);
        }
      }

      final profile = await _localDataSource.getProfile();
      final roles = await _localDataSource.getRoles();
      final cuentas = await _localDataSource.getCuentas();

      if (profile == null) {
        return const Result.success(null);
      }

      final user = AuthUser(
        id: session.userId,
        email: session.email,
        profile: profile,
        roles: roles,
        cuentasAsignadas: cuentas,
      );

      return Result.success(user);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<bool> isAuthenticated() async {
    // Primero verificar si hay sesión local guardada
    final session = await _localDataSource.getSession();
    if (session != null && !session.isExpired) {
      return true;
    }

    // Si hay sesión pero expirada, aún podemos considerar autenticado
    // si tenemos perfil local (para modo offline con LUS)
    if (session != null) {
      final profile = await _localDataSource.getProfile();
      return profile != null;
    }

    return false;
  }

  @override
  Stream<AuthUser?> watchAuthState() => _authStateController.stream;

  @override
  Future<Result<AuthUser, Failure>> signInWithEmail({
    required String email,
    required String password,
  }) async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      // Login en Supabase
      final session = await _remoteDataSource!.signInWithEmail(
        email: email,
        password: password,
      );

      // Obtener perfil y roles
      final profile = await _remoteDataSource!.fetchWorkerProfile(session.userId);
      if (profile == null) {
        return const Result.failure(AuthFailure(message: 'Perfil no encontrado'));
      }

      final roles = await _remoteDataSource!.fetchUserRoles(session.userId);
      final cuentas = await _remoteDataSource!.fetchUserCuentas(session.userId);

      // Guardar localmente
      await _localDataSource.saveSession(session);
      await _localDataSource.saveProfile(profile);
      await _localDataSource.saveRoles(roles);
      await _localDataSource.saveCuentas(cuentas);

      final user = AuthUser(
        id: session.userId,
        email: email,
        profile: profile,
        roles: roles,
        cuentasAsignadas: cuentas,
      );

      _authStateController.add(user);
      return Result.success(user);
    } catch (e) {
      return Result.failure(AuthFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> signOut() async {
    try {
      // Cerrar sesión remota si hay conexión
      if (_remoteDataSource != null) {
        try {
          await _remoteDataSource!.signOut();
        } catch (_) {
          // Ignorar errores de red en signOut
        }
      }

      // Limpiar datos locales
      await _localDataSource.clearAll();
      _authStateController.add(null);

      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> resetPassword(String email) async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      await _remoteDataSource!.resetPassword(email);
      return const Result.success(null);
    } catch (e) {
      return Result.failure(AuthFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      await _remoteDataSource!.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      return const Result.success(null);
    } catch (e) {
      return Result.failure(AuthFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> refreshToken() async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      final newSession = await _remoteDataSource!.refreshToken();
      await _localDataSource.saveSession(newSession);
      return const Result.success(null);
    } catch (e) {
      return Result.failure(AuthFailure(message: e.toString()));
    }
  }

  @override
  Future<String?> getAccessToken() async {
    final session = await _localDataSource.getSession();
    return session?.accessToken;
  }

  void dispose() {
    _authStateController.close();
  }
}
