import 'package:supabase_flutter/supabase_flutter.dart';

import '../logging/worker_logger.dart';
import 'worker_auth_storage.dart';

const _logger = WorkerLogger(tag: 'WorkerSupabase');

/// Cliente de Supabase para uso en workers de background.
///
/// Maneja la autenticación usando tokens guardados en WorkerAuthStorage,
/// ya que el cliente normal de Supabase no está disponible en isolates.
///
/// Estrategia de auth (en orden):
/// 1. Restaurar sesión con access + refresh tokens guardados
/// 2. Si el refresh token fue consumido por el main app, re-leer tokens frescos
/// 3. Si todo falla, re-autenticarse con email+password guardados
class WorkerSupabaseClient {
  WorkerSupabaseClient._();

  static SupabaseClient? _client;
  static WorkerAuthCredentials? _credentials;

  /// Inicializa el cliente con las credenciales guardadas.
  ///
  /// Retorna null si no hay credenciales o falló la inicialización.
  static Future<SupabaseClient?> initialize() async {
    try {
      // Obtener credenciales guardadas
      _credentials = await WorkerAuthStorage.getCredentials();
      if (_credentials == null) {
        _logger.info('No saved credentials found');
        return null;
      }

      // Crear cliente con URL y anon key
      _client = SupabaseClient(
        _credentials!.supabaseUrl,
        _credentials!.supabaseAnonKey,
        authOptions: const AuthClientOptions(
          autoRefreshToken: false, // Lo manejamos manualmente
        ),
      );

      // Restaurar sesión
      final restored = await _restoreSession();
      if (!restored) {
        _logger.warn('Could not restore session');
        return null;
      }

      return _client;
    } catch (e) {
      _logger.error('Error initializing', exception: e);
      return null;
    }
  }

  /// Restaura la sesión usando los tokens guardados.
  static Future<bool> _restoreSession() async {
    if (_client == null || _credentials == null) return false;

    try {
      // Intentar setSession con el refresh token actual
      final response =
          await _client!.auth.setSession(_credentials!.refreshToken);
      if (response.session != null) {
        await _saveSessionTokens(response.session!);
        return true;
      }
    } catch (e) {
      _logger.warn('setSession failed, trying fallbacks', ctx: {
        'error': e.toString(),
      });

      // Si el refresh token fue consumido por auto-refresh del main app,
      // re-leer tokens frescos escritos por el listener de onAuthStateChange
      if (await _retryWithFreshTokens()) return true;

      // Último recurso: re-autenticarse con email+password
      if (await _reAuthenticate()) return true;
    }

    return false;
  }

  /// Re-lee credenciales del storage (pueden haber sido actualizadas
  /// por el listener de onAuthStateChange en el main app).
  static Future<bool> _retryWithFreshTokens() async {
    try {
      final freshCreds = await WorkerAuthStorage.getCredentials();
      if (freshCreds == null) return false;

      // Si el refresh token es el mismo, no tiene sentido reintentar
      if (freshCreds.refreshToken == _credentials!.refreshToken) return false;

      _logger.info('Found fresh tokens, retrying setSession');
      _credentials = freshCreds;

      final response =
          await _client!.auth.setSession(freshCreds.refreshToken);
      if (response.session != null) {
        await _saveSessionTokens(response.session!);
        return true;
      }
    } catch (e) {
      _logger.warn('Retry with fresh tokens failed', ctx: {
        'error': e.toString(),
      });
    }
    return false;
  }

  /// Re-autenticación con email+password guardados como último recurso.
  static Future<bool> _reAuthenticate() async {
    if (_client == null || _credentials == null) return false;
    if (!_credentials!.canReAuthenticate) {
      _logger.warn('No email/password stored, cannot re-authenticate');
      return false;
    }

    try {
      _logger.info('Re-authenticating with stored credentials');
      final response = await _client!.auth.signInWithPassword(
        email: _credentials!.email!,
        password: _credentials!.password!,
      );

      if (response.session != null) {
        await _saveSessionTokens(response.session!);
        _logger.info('Re-authentication successful');
        return true;
      }
    } catch (e) {
      _logger.error('Re-authentication failed', exception: e);
    }
    return false;
  }

  /// Guarda los tokens de sesión actualizados en WorkerAuthStorage.
  static Future<void> _saveSessionTokens(Session session) async {
    await WorkerAuthStorage.updateTokens(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken ?? _credentials!.refreshToken,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        (session.expiresAt ?? 0) * 1000,
      ),
    );
  }

  /// Refresca la sesión y guarda los nuevos tokens.
  static Future<bool> refreshSession() async {
    if (_client == null || _credentials == null) return false;

    try {
      // Re-leer tokens frescos por si el main app los actualizó
      final freshCreds = await WorkerAuthStorage.getCredentials();
      if (freshCreds != null) _credentials = freshCreds;

      final response =
          await _client!.auth.setSession(_credentials!.refreshToken);

      if (response.session != null) {
        await _saveSessionTokens(response.session!);
        _logger.info('Session refreshed successfully');
        return true;
      }

      _logger.warn('setSession did not return a session');
    } catch (e) {
      _logger.warn('Token refresh failed, trying re-auth', ctx: {
        'error': e.toString(),
      });

      // Fallback: re-autenticarse con password
      if (await _reAuthenticate()) return true;
    }

    return false;
  }

  /// Obtiene el cliente actual (debe llamar initialize primero).
  static SupabaseClient? get client => _client;

  /// Verifica si el cliente está autenticado.
  static bool get isAuthenticated =>
      _client != null && _client!.auth.currentSession != null;

  /// Cierra el cliente.
  static Future<void> close() async {
    _client?.dispose();
    _client = null;
    _credentials = null;
    await WorkerAuthStorage.close();
  }
}
