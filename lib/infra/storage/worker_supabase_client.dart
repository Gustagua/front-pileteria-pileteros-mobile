import 'package:supabase_flutter/supabase_flutter.dart';

import 'worker_auth_storage.dart';

/// Cliente de Supabase para uso en workers de background.
///
/// Maneja la autenticación usando tokens guardados en WorkerAuthStorage,
/// ya que el cliente normal de Supabase no está disponible en isolates.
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
        // ignore: avoid_print
        print('[WorkerSupabase] No hay credenciales guardadas');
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
        // ignore: avoid_print
        print('[WorkerSupabase] No se pudo restaurar la sesión');
        return null;
      }

      return _client;
    } catch (e) {
      // ignore: avoid_print
      print('[WorkerSupabase] Error inicializando: $e');
      return null;
    }
  }

  /// Restaura la sesión usando los tokens guardados.
  static Future<bool> _restoreSession() async {
    if (_client == null || _credentials == null) return false;

    try {
      // Si el access token está vigente, usarlo directamente
      if (_credentials!.hasValidAccessToken) {
        final response = await _client!.auth.setSession(_credentials!.refreshToken);
        return response.session != null;
      }

      // Si expiró, hacer refresh
      return await refreshSession();
    } catch (e) {
      // ignore: avoid_print
      print('[WorkerSupabase] Error restaurando sesión: $e');
      
      // Intentar refresh como fallback
      try {
        return await refreshSession();
      } catch (_) {
        return false;
      }
    }
  }

  /// Refresca la sesión y guarda los nuevos tokens.
  static Future<bool> refreshSession() async {
    if (_client == null || _credentials == null) return false;

    try {
      // Intentar restaurar con el refresh token
      final response = await _client!.auth.setSession(_credentials!.refreshToken);
      
      if (response.session == null) {
        // ignore: avoid_print
        print('[WorkerSupabase] setSession no retornó sesión');
        return false;
      }

      final session = response.session!;
      
      // Guardar nuevos tokens
      await WorkerAuthStorage.updateTokens(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken ?? _credentials!.refreshToken,
        expiresAt: DateTime.fromMillisecondsSinceEpoch(
          (session.expiresAt ?? 0) * 1000,
        ),
      );

      // ignore: avoid_print
      print('[WorkerSupabase] Sesión refrescada exitosamente');
      return true;
    } catch (e) {
      // ignore: avoid_print
      print('[WorkerSupabase] Error refrescando sesión: $e');
      return false;
    }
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
