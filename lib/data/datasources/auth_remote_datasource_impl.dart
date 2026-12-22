import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart'
    hide ConsoleLogger, LoggerPort, NullLogger;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../infra/logging/console_logger.dart';
import 'auth_datasource.dart';

/// Implementación de AuthRemoteDataSource usando Supabase Auth.
class AuthRemoteDataSourceImpl implements AuthRemoteDataSource {
  AuthRemoteDataSourceImpl();

  final _logger = ConsoleLogger(tag: 'AuthRemote');

  /// Obtiene el cliente de Supabase de forma lazy (después de inicialización).
  SupabaseClient get _client => Supabase.instance.client;

  @override
  Future<AuthSession> signInWithEmail({
    required String email,
    required String password,
  }) async {
    if (kDebugMode) {
      _logger.debug('signInWithEmail starting', ctx: {
        'env': EnvironmentConfig.current.name,
        'url': EnvironmentConfig.supabaseUrl,
        'key_format': EnvironmentConfig.isPublishableKey ? 'sb_publishable' : 'JWT',
      });
    }

    try {
      final response = await _client.auth.signInWithPassword(
        email: email,
        password: password,
      ).timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          throw TimeoutException(
            'Login timeout - verificar conexión a ${EnvironmentConfig.supabaseUrl}',
          );
        },
      );
      
      if (kDebugMode) {
        _logger.debug('Response received', ctx: {'hasSession': response.session != null});
      }

      final session = response.session;
      if (session == null) {
        throw Exception('No se pudo obtener la sesión');
      }

      if (kDebugMode) {
        _logger.info('Login successful', ctx: {'userId': session.user.id});
      }

      // BUG FIX: si Supabase no retorna refreshToken (null o vacío) la sesión
      // queda inutilizable: el siguiente setSession('') falla y forzamos
      // re-login innecesario. Preferimos errorar acá explícitamente para que
      // el caller lo maneje (mostrar error de servidor) en vez de persistir
      // credenciales corruptas.
      final refreshToken = session.refreshToken;
      if (refreshToken == null || refreshToken.isEmpty) {
        _logger.error('Login response missing refreshToken', ctx: {
          'user_id': session.user.id,
          'access_token_present': true,
        });
        throw StateError(
          'Supabase signIn no retornó refreshToken (sesión inválida)',
        );
      }

      return AuthSession(
        accessToken: session.accessToken,
        refreshToken: refreshToken,
        userId: session.user.id,
        email: session.user.email ?? email,
        expiresAt: DateTime.fromMillisecondsSinceEpoch(
          (session.expiresAt ?? 0) * 1000,
        ),
      );
    } on AuthException catch (e) {
      if (kDebugMode) {
        _logger.warn('AuthException', ctx: {'message': e.message});
      }
      rethrow;
    } on TimeoutException {
      if (kDebugMode) {
        _logger.warn('Timeout after 15s');
        await _logHealthDiagnostic();
      }
      rethrow;
    } catch (e, st) {
      if (kDebugMode) {
        _logger.error('Login error', exception: e, stackTrace: st);
        await _logHealthDiagnostic();
      }
      rethrow;
    }
  }

  /// Corre el health check sólo en debug y sólo cuando un login falló por
  /// red/timeout, para dejar contexto en los logs sin pagar la latencia
  /// del check en el camino feliz de cada login.
  Future<void> _logHealthDiagnostic() async {
    try {
      final health = await SupabaseHealthCheck.instance.checkHealth();
      _logger.warn('Health diagnostic (post-fail)', ctx: {
        'isHealthy': health.isHealthy,
        'apiReachable': health.apiReachable,
        'authReachable': health.authReachable,
        'dbReachable': health.dbReachable,
        'latencyMs': health.latencyMs,
        'error': health.error,
      });
    } catch (_) {
      // No deberíamos enmascarar el error original con uno de diagnóstico.
    }
  }

  @override
  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  @override
  Future<void> resetPassword(String email) async {
    await _client.auth.resetPasswordForEmail(email);
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _client.auth.updateUser(
      UserAttributes(password: newPassword),
    );
  }

  @override
  Future<AuthSession> refreshToken() async {
    final response = await _client.auth.refreshSession();
    final session = response.session;

    if (session == null) {
      throw Exception('No se pudo refrescar la sesión');
    }

    final refreshToken = session.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      _logger.error('Refresh response missing refreshToken', ctx: {
        'user_id': session.user.id,
      });
      throw StateError(
        'Supabase refreshSession no retornó refreshToken',
      );
    }

    return AuthSession(
      accessToken: session.accessToken,
      refreshToken: refreshToken,
      userId: session.user.id,
      email: session.user.email ?? '',
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        (session.expiresAt ?? 0) * 1000,
      ),
    );
  }

  @override
  Future<AuthSession?> getCurrentSession() async {
    final session = _client.auth.currentSession;
    if (session == null) return null;

    final refreshToken = session.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      // Sesión activa en SDK pero sin refresh token: tratamos como ausente
      // para evitar persistir un placeholder vacío que rompa el worker.
      return null;
    }

    return AuthSession(
      accessToken: session.accessToken,
      refreshToken: refreshToken,
      userId: session.user.id,
      email: session.user.email ?? '',
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        (session.expiresAt ?? 0) * 1000,
      ),
    );
  }

  @override
  Stream<AuthSession?> watchSession() {
    return _client.auth.onAuthStateChange.map((event) {
      final session = event.session;
      if (session == null) return null;

      final refreshToken = session.refreshToken;
      if (refreshToken == null || refreshToken.isEmpty) {
        // Mismo razonamiento que getCurrentSession: no propagamos sesiones
        // sin refresh token para evitar guardar credenciales corruptas.
        return null;
      }

      return AuthSession(
        accessToken: session.accessToken,
        refreshToken: refreshToken,
        userId: session.user.id,
        email: session.user.email ?? '',
        expiresAt: DateTime.fromMillisecondsSinceEpoch(
          (session.expiresAt ?? 0) * 1000,
        ),
      );
    });
  }

  @override
  Future<WorkerProfile?> fetchWorkerProfile(String userId) async {
    try {
      final response = await _client
          .schema('worker')
          .from('profiles')
          .select()
          .eq('id', userId)
          .maybeSingle();

      if (response == null) return null;

      return WorkerProfile.fromJson(response);
    } catch (e) {
      // Si falla por permisos o no existe, retornar null
      return null;
    }
  }

  @override
  Future<List<Role>> fetchUserRoles(String userId) async {
    try {
      // Obtener los role_ids del usuario desde user_roles
      final userRolesResponse = await _client
          .schema('worker')
          .from('user_roles')
          .select('role_id')
          .eq('user_id', userId);

      if (userRolesResponse.isEmpty) return [];

      final roleIds = (userRolesResponse as List)
          .map((e) => e['role_id'] as int)
          .toList();

      // Obtener los roles completos
      final rolesResponse = await _client
          .schema('worker')
          .from('roles')
          .select()
          .inFilter('id', roleIds);

      return (rolesResponse as List)
          .map((e) => Role.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      return [];
    }
  }

  @override
  Future<List<String>> fetchUserCuentas(String userId) async {
    try {
      final response = await _client
          .schema('worker')
          .from('user_cuentas')
          .select('cuenta_id')
          .eq('user_id', userId);

      return (response as List)
          .map((e) => e['cuenta_id'] as String)
          .toList();
    } catch (e) {
      return [];
    }
  }
}
