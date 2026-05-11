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
/// Estrategia de auth (en orden):
///   1. **Worker token dedicado** (camino principal): canjeado por edge
///      function `exchange-worker-token`. No compite con el refresh token
///      del main app, eliminando race conditions.
///   2. **Refresh token compartido** (fallback legacy): para builds anteriores
///      que aún no emitieron worker token. Se mantiene durante la transición.
///
/// El worker NUNCA debe modificar el refresh token compartido — ese flujo
/// es exclusivo del main app vía el listener de onAuthStateChange.
class WorkerSupabaseClient {
  WorkerSupabaseClient._();

  static SupabaseClient? _client;
  static WorkerAuthCredentials? _credentials;
  static WorkerAccessToken? _workerAccessToken;

  /// Inicializa el cliente con las credenciales guardadas.
  ///
  /// Retorna [WorkerInitSuccess] con el cliente listo, o [WorkerInitFailure]
  /// indicando si el fallo se debe a credenciales ausentes o transitorio.
  static Future<WorkerInitResult> initialize() async {
    try {
      _credentials = await WorkerAuthStorage.getCredentials();
      if (_credentials == null) {
        _logger.info('No saved credentials found - user needs to log in');
        return WorkerInitFailure(WorkerInitFailureReason.noCredentials);
      }

      // Determinar URL y anonKey efectivos. Preferimos build-time si están
      // disponibles (puede haber cambiado el formato de key entre versiones
      // de la app — ej. JWT → sb_publishable_*).
      final effectiveUrl = _currentBuildUrl() ?? _credentials!.supabaseUrl;
      final effectiveAnonKey =
          _currentBuildAnonKey() ?? _credentials!.supabaseAnonKey;

      _client = SupabaseClient(
        effectiveUrl,
        effectiveAnonKey,
        authOptions: const AuthClientOptions(
          autoRefreshToken: false, // Manejo manual.
        ),
      );

      // 1. Camino principal: worker token dedicado.
      final workerTokenStored = await WorkerAuthStorage.getWorkerToken();
      if (workerTokenStored != null && !workerTokenStored.isExpired) {
        final ok = await _initWithWorkerToken(
          workerTokenStored,
          effectiveUrl,
          effectiveAnonKey,
        );
        if (ok) {
          return WorkerInitSuccess(_client!);
        }
        _logger.warn(
          'Worker token failed (revoked/invalid). Falling back to refresh token',
        );
      }

      // 2. Fallback legacy: refresh token compartido.
      final ok = await _initWithRefreshToken();
      if (ok) {
        return WorkerInitSuccess(_client!);
      }

      _logger.error(
        'Could not authenticate worker via worker_token nor refresh token',
      );
      return WorkerInitFailure(WorkerInitFailureReason.transientFailure);
    } catch (e) {
      _logger.error('Error initializing', exception: e);
      return WorkerInitFailure(WorkerInitFailureReason.transientFailure);
    }
  }

  /// Camino principal: canjea el worker_token por un access token corto.
  static Future<bool> _initWithWorkerToken(
    WorkerTokenStored stored,
    String supabaseUrl,
    String anonKey,
  ) async {
    if (_client == null) return false;

    final tokenClient = WorkerTokenClient(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
    );

    try {
      final accessToken = await tokenClient.exchangeWorkerToken(
        workerToken: stored.token,
      );
      _workerAccessToken = accessToken;

      // Inyectar el access token directamente en el cliente HTTP del SDK.
      // No usamos setSession() porque eso requiere refresh token; tenemos
      // solo un access token corto. Sobrescribimos el header global.
      _client!.headers['Authorization'] = 'Bearer ${accessToken.accessToken}';

      _logger.info('Worker authenticated via worker_token', ctx: {
        'user_id': accessToken.userId,
        'expires_at': accessToken.expiresAt.toIso8601String(),
      });
      return true;
    } on WorkerTokenException catch (e) {
      _logger.warn('exchange-worker-token failed', ctx: {
        'status': e.statusCode,
        'message': e.message,
        'permanent': e.isPermanent,
      });

      if (e.isPermanent) {
        // Token revocado/inválido — limpiamos para que el próximo run no
        // vuelva a intentarlo. Caemos a refresh token fallback.
        await WorkerAuthStorage.clearWorkerToken();
      }
      return false;
    } catch (e) {
      _logger.warn('exchange-worker-token threw', ctx: {'error': e.toString()});
      return false;
    } finally {
      tokenClient.dispose();
    }
  }

  /// Fallback: restaura sesión con el refresh token compartido (legacy).
  static Future<bool> _initWithRefreshToken() async {
    if (_client == null || _credentials == null) return false;

    try {
      final response =
          await _client!.auth.setSession(_credentials!.refreshToken);

      if (response.session != null) {
        await _saveSessionTokens(response.session!);
        _logger.info('Worker authenticated via refresh token (legacy fallback)');
        return true;
      }

      _logger.warn('setSession returned null session');
    } catch (e) {
      _logger.warn('setSession failed', ctx: {'error': e.toString()});
    }

    return false;
  }

  /// Guarda los tokens de sesión actualizados en WorkerAuthStorage.
  /// Solo se usa en el fallback de refresh token (legacy).
  static Future<void> _saveSessionTokens(Session session) async {
    final newRefreshToken = session.refreshToken;
    if (newRefreshToken == null || newRefreshToken.isEmpty) {
      _logger.warn(
        'Session sin refreshToken, preservando el anterior',
      );
      await WorkerAuthStorage.updateTokens(
        accessToken: session.accessToken,
        refreshToken: _credentials!.refreshToken,
        expiresAt: DateTime.fromMillisecondsSinceEpoch(
          (session.expiresAt ?? 0) * 1000,
        ),
      );
      return;
    }

    await WorkerAuthStorage.updateTokens(
      accessToken: session.accessToken,
      refreshToken: newRefreshToken,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        (session.expiresAt ?? 0) * 1000,
      ),
    );
  }

  /// Refresca la sesión.
  ///
  /// Si tenemos worker token: re-canjea (transparente, no consume nada
  /// permanente).
  /// Sino: usa el refresh token compartido como fallback.
  static Future<bool> refreshSession() async {
    if (_client == null) return false;

    // Camino principal: re-canjear worker token si está disponible.
    final stored = await WorkerAuthStorage.getWorkerToken();
    if (stored != null && !stored.isExpired) {
      final url = _currentBuildUrl() ?? _credentials?.supabaseUrl;
      final key = _currentBuildAnonKey() ?? _credentials?.supabaseAnonKey;
      if (url != null && key != null) {
        final ok = await _initWithWorkerToken(stored, url, key);
        if (ok) return true;
      }
    }

    // Fallback legacy.
    if (_credentials == null) return false;
    return _initWithRefreshToken();
  }

  /// Lee el anonKey compilado en el build actual (dart-define).
  static String? _currentBuildAnonKey() {
    try {
      EnvironmentConfig.initializeFromBuild();
      final key = EnvironmentConfig.supabaseAnonKey;
      return key.isNotEmpty ? key : null;
    } catch (_) {
      return null;
    }
  }

  /// Lee la URL compilada en el build actual.
  static String? _currentBuildUrl() {
    try {
      EnvironmentConfig.initializeFromBuild();
      final url = EnvironmentConfig.supabaseUrl;
      return url.isNotEmpty ? url : null;
    } catch (_) {
      return null;
    }
  }

  /// Obtiene el cliente actual (debe llamar initialize primero).
  static SupabaseClient? get client => _client;

  /// Verifica si el cliente está autenticado.
  static bool get isAuthenticated {
    if (_client == null) return false;
    if (_workerAccessToken != null) {
      return DateTime.now().isBefore(_workerAccessToken!.expiresAt);
    }
    return _client!.auth.currentSession != null;
  }

  /// Cierra el cliente.
  static Future<void> close() async {
    _client?.dispose();
    _client = null;
    _credentials = null;
    _workerAccessToken = null;
    await WorkerAuthStorage.close();
  }
}
