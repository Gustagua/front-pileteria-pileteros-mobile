import 'package:gustagua_core/gustagua_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../logging/worker_logger.dart';
import 'worker_auth_storage.dart';

const _logger = WorkerLogger(tag: 'WorkerSupabase');

// ══════════════════════════════════════════════════════════════════════════════
// WORKER INIT RESULT
// ══════════════════════════════════════════════════════════════════════════════

/// Resultado de inicializar el cliente de Supabase en un worker.
sealed class WorkerInitResult {}

/// Inicialización exitosa — contiene el cliente listo para usar.
final class WorkerInitSuccess extends WorkerInitResult {
  WorkerInitSuccess(this.client);
  final SupabaseClient client;
}

/// Causas posibles de fallo al inicializar.
enum WorkerInitFailureReason {
  /// No hay credenciales guardadas (el usuario cerró sesión o nunca inició).
  /// No tiene sentido reintentar: hay que esperar a que el usuario abra la app.
  noCredentials,

  /// Fallo transitorio (red, refresh token expirado temporalmente, etc.).
  /// Vale la pena reintentar con backoff.
  transientFailure,
}

/// Inicialización fallida — indica la razón para que el llamador decida si
/// reintentar o abortar el retry de Workmanager.
final class WorkerInitFailure extends WorkerInitResult {
  WorkerInitFailure(this.reason);
  final WorkerInitFailureReason reason;
}

/// Cliente de Supabase para uso en workers de background.
///
/// Maneja la autenticación usando tokens guardados en WorkerAuthStorage,
/// ya que el cliente normal de Supabase no está disponible en isolates.
///
/// Estrategia de auth (en orden):
/// 1. Restaurar sesión con access + refresh tokens guardados
/// 2. Si el refresh token fue consumido por el main app, re-leer tokens frescos
/// 3. Si todo falla, registrar error (requiere que el usuario abra la app)
class WorkerSupabaseClient {
  WorkerSupabaseClient._();

  static SupabaseClient? _client;
  static WorkerAuthCredentials? _credentials;

  /// Inicializa el cliente con las credenciales guardadas.
  ///
  /// Retorna [WorkerInitSuccess] con el cliente listo, o [WorkerInitFailure]
  /// indicando si el fallo se debe a credenciales ausentes ([WorkerInitFailureReason.noCredentials])
  /// o a un error transitorio ([WorkerInitFailureReason.transientFailure]).
  static Future<WorkerInitResult> initialize() async {
    try {
      // Obtener credenciales guardadas
      _credentials = await WorkerAuthStorage.getCredentials();
      if (_credentials == null) {
        _logger.info('No saved credentials found - user needs to log in');
        return WorkerInitFailure(WorkerInitFailureReason.noCredentials);
      }

      // Crear cliente con URL y anon key.
      // Preferir el key compilado en el build actual sobre el almacenado,
      // ya que puede haber cambiado de formato (JWT → sb_publishable_* o
      // viceversa) entre versiones de la app.
      final buildAnonKey = _currentBuildAnonKey();
      final effectiveAnonKey = buildAnonKey ?? _credentials!.supabaseAnonKey;
      if (buildAnonKey != null && buildAnonKey != _credentials!.supabaseAnonKey) {
        final storedFormat = _credentials!.supabaseAnonKey.startsWith('sb_publishable_')
            ? 'publishable (sb_*)'
            : 'JWT (eyJ...)';
        final buildFormat = buildAnonKey.startsWith('sb_publishable_')
            ? 'publishable (sb_*)'
            : 'JWT (eyJ...)';
        _logger.info('Using build-time anonKey instead of stored one', ctx: {
          'stored_format': storedFormat,
          'build_format': buildFormat,
        });
      }

      _client = SupabaseClient(
        _credentials!.supabaseUrl,
        effectiveAnonKey,
        authOptions: const AuthClientOptions(
          autoRefreshToken: false, // Lo manejamos manualmente
        ),
      );

      // Restaurar sesión
      final restored = await _restoreSession();
      if (!restored) {
        _logger.warn('Could not restore session');
        return WorkerInitFailure(WorkerInitFailureReason.transientFailure);
      }

      return WorkerInitSuccess(_client!);
    } catch (e) {
      _logger.error('Error initializing', exception: e);
      return WorkerInitFailure(WorkerInitFailureReason.transientFailure);
    }
  }

  /// Restaura la sesión usando los tokens guardados.
  static Future<bool> _restoreSession() async {
    if (_client == null || _credentials == null) return false;

    try {
      // Intentar setSession con el refresh token actual
      final response =
          await _client!.auth.setSession(_credentials!.refreshToken);

      // Manejar explícitamente el caso session == null sin excepción
      if (response.session != null) {
        await _saveSessionTokens(response.session!);
        return true;
      }

      _logger.warn('setSession returned null session, trying fallbacks');
    } catch (e) {
      _logger.warn('setSession failed, trying fallbacks', ctx: {
        'error': e.toString(),
      });
    }

    // Si setSession falla O retorna null, intentar fallbacks
    // Si el refresh token fue consumido por auto-refresh del main app,
    // re-leer tokens frescos escritos por el listener de onAuthStateChange
    if (await _retryWithFreshTokens()) return true;

    // No hay más fallbacks: el worker necesita que el usuario abra la app
    _logger.error('Could not restore session - user needs to open the app');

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

      // Manejar explícitamente el caso session == null sin excepción
      if (response.session != null) {
        await _saveSessionTokens(response.session!);
        _logger.info('Session refreshed successfully');
        return true;
      }

      _logger.warn('setSession did not return a session, trying fallbacks');

      // Si setSession no retorna sesión, intentar retry con tokens frescos
      if (await _retryWithFreshTokens()) return true;
    } catch (e) {
      _logger.warn('Token refresh failed, trying retry with fresh tokens', ctx: {
        'error': e.toString(),
      });

      // Fallback: retry con tokens frescos del main app
      if (await _retryWithFreshTokens()) return true;
    }

    _logger.error('Could not refresh session - user needs to open the app');
    return false;
  }

  /// Lee el anonKey compilado en el build actual (dart-define).
  ///
  /// Retorna null si EnvironmentConfig lanza (e.g. key no definido en
  /// un build local sin dart-defines).
  static String? _currentBuildAnonKey() {
    try {
      EnvironmentConfig.initializeFromBuild();
      final key = EnvironmentConfig.supabaseAnonKey;
      return key.isNotEmpty ? key : null;
    } catch (_) {
      return null;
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
