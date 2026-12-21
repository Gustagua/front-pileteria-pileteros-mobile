import 'dart:async';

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

  /// El token de acceso que dejó la app venció (dura una hora). El worker no
  /// lo renueva: lo pendiente espera a que se abra la app, que es la única
  /// dueña de la sesión.
  accessTokenExpired,

  /// No se pudieron leer las credenciales (fallo local de disco o de Hive).
  /// Vale la pena reintentar con backoff.
  credentialsUnreadable,
}

/// Inicialización fallida — indica la razón para que el llamador decida qué
/// devolver a Workmanager.
final class WorkerInitFailure extends WorkerInitResult {
  WorkerInitFailure(this.reason);
  final WorkerInitFailureReason reason;
}

/// Construye el cliente de Supabase del worker a partir de un token fijo.
typedef WorkerClientFactory =
    SupabaseClient Function(
      String url,
      String anonKey,
      Future<String?> Function() accessToken,
    );

/// Cliente de Supabase para uso en workers de background.
///
/// **El worker no es dueño de la sesión.** Usa el token de acceso vigente que
/// la app deja en [WorkerAuthStorage] en cada renovación y nunca renueva ni
/// restaura la sesión (ni `setSession` ni `refreshSession`): el token de
/// renovación de Supabase se usa una sola vez, y si el worker lo rotara la app
/// quedaría con uno viejo y el servidor revocaría la sesión (D-11).
///
/// El cliente se arma con la opción `accessToken` del SDK, que lo deja sin
/// cliente de auth (`client.auth` falla): no hay forma de que haga una llamada
/// de autenticación. Armarlo no usa la red, así que una corrida sin pendientes
/// no toca la autenticación.
///
/// Si el token venció, [initialize] devuelve
/// [WorkerInitFailureReason.accessTokenExpired] y el worker termina sin subir.
class WorkerSupabaseClient {
  WorkerSupabaseClient._();

  static SupabaseClient? _client;

  /// Margen antes del vencimiento con el que un token ya no se usa: el worker
  /// necesita tiempo para subir.
  static const Duration expiryMargin = Duration(minutes: 5);

  /// Arma el cliente con las credenciales guardadas.
  ///
  /// [readCredentials], [clientFactory] y [now] existen para los tests.
  static Future<WorkerInitResult> initialize({
    Future<WorkerAuthCredentials?> Function()? readCredentials,
    WorkerClientFactory? clientFactory,
    DateTime Function()? now,
  }) async {
    try {
      final credentials =
          await (readCredentials ?? WorkerAuthStorage.getCredentials)();
      if (credentials == null) {
        _logger.info('No saved credentials found - user needs to log in');
        return WorkerInitFailure(WorkerInitFailureReason.noCredentials);
      }

      final token = credentials.accessToken;
      final expiresAt = credentials.expiresAt;
      final clock = now ?? DateTime.now;
      if (token == null ||
          token.isEmpty ||
          expiresAt == null ||
          !clock().isBefore(expiresAt.subtract(expiryMargin))) {
        _logger.info(
          'Access token expired - pending items wait for the app to open',
        );
        return WorkerInitFailure(WorkerInitFailureReason.accessTokenExpired);
      }

      // Preferimos build-time si están disponibles (puede haber cambiado el
      // formato de key entre versiones de la app — ej. JWT → sb_publishable_*).
      final effectiveUrl = _currentBuildUrl() ?? credentials.supabaseUrl;
      final effectiveAnonKey =
          _currentBuildAnonKey() ?? credentials.supabaseAnonKey;

      final client = (clientFactory ?? _defaultFactory)(
        effectiveUrl,
        effectiveAnonKey,
        () async => token,
      );
      _client = client;
      return WorkerInitSuccess(client);
    } catch (e) {
      _logger.error('Error initializing', exception: e);
      return WorkerInitFailure(WorkerInitFailureReason.credentialsUnreadable);
    }
  }

  static SupabaseClient _defaultFactory(
    String url,
    String anonKey,
    Future<String?> Function() accessToken,
  ) => SupabaseClient(url, anonKey, accessToken: accessToken);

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

  /// Cierra el cliente.
  static Future<void> close() async {
    unawaited(_client?.dispose());
    _client = null;
    await WorkerAuthStorage.close();
  }
}
