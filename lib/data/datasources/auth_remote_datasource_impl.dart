import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_datasource.dart';

/// Implementación de AuthRemoteDataSource usando Supabase Auth.
class AuthRemoteDataSourceImpl implements AuthRemoteDataSource {
  AuthRemoteDataSourceImpl();

  /// Obtiene el cliente de Supabase de forma lazy (después de inicialización).
  SupabaseClient get _client => Supabase.instance.client;

  @override
  Future<AuthSession> signInWithEmail({
    required String email,
    required String password,
  }) async {
    if (kDebugMode) {
      debugPrint('[AuthRemote] signInWithEmail iniciando...');
      debugPrint('[AuthRemote] Entorno: ${EnvironmentConfig.current.name}');
      debugPrint('[AuthRemote] URL: ${EnvironmentConfig.supabaseUrl}');
      
      // Health check antes de intentar login
      debugPrint('[AuthRemote] Ejecutando health check...');
      final health = await SupabaseHealthCheck.instance.checkHealth();
      debugPrint('[AuthRemote] Health: $health');
      
      if (!health.isHealthy) {
        debugPrint('[AuthRemote] ⚠️ Supabase no está healthy!');
        if (!health.apiReachable) {
          debugPrint('[AuthRemote] ❌ API no alcanzable - problema de red/docker');
        }
        if (!health.authReachable) {
          debugPrint('[AuthRemote] ❌ Auth no alcanzable - servicio caído');
        }
        if (!health.dbReachable) {
          debugPrint('[AuthRemote] ❌ DB no alcanzable - problema de conexión');
        }
      }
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
        debugPrint('[AuthRemote] Respuesta recibida: ${response.session != null}');
      }

      final session = response.session;
      if (session == null) {
        throw Exception('No se pudo obtener la sesión');
      }

      if (kDebugMode) {
        debugPrint('[AuthRemote] Login exitoso, userId: ${session.user.id}');
      }
      
      return AuthSession(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken ?? '',
        userId: session.user.id,
        email: session.user.email ?? email,
        expiresAt: DateTime.fromMillisecondsSinceEpoch(
          (session.expiresAt ?? 0) * 1000,
        ),
      );
    } on AuthException catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthRemote] AuthException: ${e.message}');
      }
      rethrow;
    } on TimeoutException {
      if (kDebugMode) {
        debugPrint('[AuthRemote] TIMEOUT después de 15s');
      }
      rethrow;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[AuthRemote] ERROR: $e');
        debugPrint('[AuthRemote] Stack: $st');
      }
      rethrow;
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

    return AuthSession(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken ?? '',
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

    return AuthSession(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken ?? '',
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

      return AuthSession(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken ?? '',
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
