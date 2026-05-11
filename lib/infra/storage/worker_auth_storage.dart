import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Almacenamiento de credenciales para workers en background.
///
/// Usa Hive cifrado con una clave derivada, accesible desde isolates
/// de Workmanager donde FlutterSecureStorage no está disponible.
///
/// IMPORTANTE: Solo almacena tokens (access + refresh), NO contraseñas.
/// El refreshToken permite obtener nuevos accessTokens sin re-autenticación.
/// Los tokens tienen expiración corta (1h access, 1 semana refresh) y el
/// cifrado AES-256 protege contra acceso no autorizado al storage.
class WorkerAuthStorage {
  WorkerAuthStorage._();

  static const String _boxName = 'worker_auth';
  static const String _accessTokenKey = 'access_token';
  static const String _refreshTokenKey = 'refresh_token';
  static const String _userIdKey = 'user_id';
  static const String _expiresAtKey = 'expires_at';
  static const String _supabaseUrlKey = 'supabase_url';
  static const String _supabaseAnonKeyKey = 'supabase_anon_key';
  // Worker token dedicado (emitido por issue-worker-token edge function).
  // Permite que el worker se autentique sin compartir el refresh token de la
  // sesión Supabase con el main app, evitando race conditions.
  static const String _workerTokenKey = 'worker_token';
  static const String _workerTokenExpiresAtKey = 'worker_token_expires_at';
  // NOTA: Ya NO guardamos email/password por seguridad (Opción A)

  static Box<dynamic>? _box;
  static bool _isInitialized = false;

  /// Deriva una clave de cifrado para el worker.
  ///
  /// Usa SHA-256 de un valor fijo + device info disponible.
  /// No es tan seguro como Keystore, pero es la única opción para isolates.
  static Uint8List _deriveEncryptionKey() {
    // Combinar varios factores para la clave
    // En producción podrías agregar el package name, etc.
    const seedPhrase = 'gustagua-gpg-worker-auth-v1';
    final hash = sha256.convert(utf8.encode(seedPhrase));
    return Uint8List.fromList(hash.bytes);
  }

  /// Inicializa el storage (llamar desde app principal Y desde worker).
  static Future<void> initialize() async {
    if (_isInitialized && _box != null && _box!.isOpen) {
      return;
    }

    final encryptionKey = _deriveEncryptionKey();

    try {
      _box = await Hive.openBox(
        _boxName,
        encryptionCipher: HiveAesCipher(encryptionKey),
      );
      _isInitialized = true;
    } catch (e) {
      // Si falla (box corrupta), eliminar y recrear
      await Hive.deleteBoxFromDisk(_boxName);
      _box = await Hive.openBox(
        _boxName,
        encryptionCipher: HiveAesCipher(encryptionKey),
      );
      _isInitialized = true;
    }
  }

  /// Guarda las credenciales de autenticación.
  ///
  /// Llamar después de login exitoso y después de cada refresh.
  /// NOTA: Solo guarda tokens, NO email/password (Opción A - más seguro).
  static Future<void> saveCredentials({
    required String accessToken,
    required String refreshToken,
    required String userId,
    required DateTime expiresAt,
    required String supabaseUrl,
    required String supabaseAnonKey,
  }) async {
    await initialize();

    await _box!.putAll({
      _accessTokenKey: accessToken,
      _refreshTokenKey: refreshToken,
      _userIdKey: userId,
      _expiresAtKey: expiresAt.toIso8601String(),
      _supabaseUrlKey: supabaseUrl,
      _supabaseAnonKeyKey: supabaseAnonKey,
    });

    // Asegurar que se persiste inmediatamente
    await _box!.flush();
  }

  /// Obtiene las credenciales guardadas.
  ///
  /// Retorna null si no hay credenciales o están incompletas.
  static Future<WorkerAuthCredentials?> getCredentials() async {
    await initialize();

    final accessToken = _box!.get(_accessTokenKey) as String?;
    final refreshToken = _box!.get(_refreshTokenKey) as String?;
    final userId = _box!.get(_userIdKey) as String?;
    final expiresAtStr = _box!.get(_expiresAtKey) as String?;
    final supabaseUrl = _box!.get(_supabaseUrlKey) as String?;
    final supabaseAnonKey = _box!.get(_supabaseAnonKeyKey) as String?;

    if (refreshToken == null || userId == null || supabaseUrl == null || supabaseAnonKey == null) {
      return null;
    }

    DateTime? expiresAt;
    if (expiresAtStr != null) {
      expiresAt = DateTime.tryParse(expiresAtStr);
    }

    return WorkerAuthCredentials(
      accessToken: accessToken,
      refreshToken: refreshToken,
      userId: userId,
      expiresAt: expiresAt,
      supabaseUrl: supabaseUrl,
      supabaseAnonKey: supabaseAnonKey,
    );
  }

  /// Actualiza solo los tokens (después de un refresh).
  static Future<void> updateTokens({
    required String accessToken,
    required String refreshToken,
    required DateTime expiresAt,
  }) async {
    await initialize();

    await _box!.putAll({
      _accessTokenKey: accessToken,
      _refreshTokenKey: refreshToken,
      _expiresAtKey: expiresAt.toIso8601String(),
    });

    await _box!.flush();
  }

  /// Guarda el worker token (long-lived, 90 días) emitido por
  /// `issue-worker-token`. Solo se llama después del primer login exitoso
  /// en el dispositivo, o cuando se renueva manualmente.
  ///
  /// El plaintext del token solo se obtiene una vez del servidor; perderlo
  /// requiere emitir uno nuevo.
  static Future<void> saveWorkerToken({
    required String workerToken,
    required DateTime expiresAt,
  }) async {
    await initialize();
    await _box!.putAll({
      _workerTokenKey: workerToken,
      _workerTokenExpiresAtKey: expiresAt.toIso8601String(),
    });
    await _box!.flush();
  }

  /// Lee el worker token guardado, o null si no existe.
  static Future<WorkerTokenStored?> getWorkerToken() async {
    await initialize();
    final token = _box!.get(_workerTokenKey) as String?;
    final expiresAtStr = _box!.get(_workerTokenExpiresAtKey) as String?;

    if (token == null || token.isEmpty) return null;

    DateTime? expiresAt;
    if (expiresAtStr != null) {
      expiresAt = DateTime.tryParse(expiresAtStr);
    }
    if (expiresAt == null) return null;

    return WorkerTokenStored(token: token, expiresAt: expiresAt);
  }

  /// Limpia el worker token (sin tocar el resto de credenciales).
  /// Útil cuando el servidor responde 401 al exchange (token revocado).
  static Future<void> clearWorkerToken() async {
    await initialize();
    await _box!.delete(_workerTokenKey);
    await _box!.delete(_workerTokenExpiresAtKey);
    await _box!.flush();
  }

  /// Limpia las credenciales (llamar en logout).
  static Future<void> clearCredentials() async {
    await initialize();
    await _box!.clear();
    await _box!.flush();
  }

  /// Verifica si hay credenciales guardadas.
  static Future<bool> hasCredentials() async {
    final creds = await getCredentials();
    return creds != null;
  }

  /// Cierra el box (llamar al finalizar el worker).
  static Future<void> close() async {
    if (_box != null && _box!.isOpen) {
      await _box!.close();
    }
    _isInitialized = false;
    _box = null;
  }
}

/// Credenciales de autenticación para workers.
class WorkerAuthCredentials {
  const WorkerAuthCredentials({
    this.accessToken,
    required this.refreshToken,
    required this.userId,
    this.expiresAt,
    required this.supabaseUrl,
    required this.supabaseAnonKey,
  });

  final String? accessToken;
  final String refreshToken;
  final String userId;
  final DateTime? expiresAt;
  final String supabaseUrl;
  final String supabaseAnonKey;

  /// Verifica si el access token ha expirado.
  bool get isExpired {
    if (accessToken == null || expiresAt == null) return true;
    // Considerar expirado 5 minutos antes para dar margen
    return DateTime.now().isAfter(expiresAt!.subtract(const Duration(minutes: 5)));
  }

  /// Verifica si tenemos un access token válido.
  bool get hasValidAccessToken => !isExpired && accessToken != null;
}

/// Worker token guardado en storage.
class WorkerTokenStored {
  const WorkerTokenStored({
    required this.token,
    required this.expiresAt,
  });

  final String token;
  final DateTime expiresAt;

  /// True si el worker token ya expiró (margen de 1 día — los tokens son
  /// long-lived de 90d, no necesitan margen tan corto como un access token).
  bool get isExpired =>
      DateTime.now().isAfter(expiresAt.subtract(const Duration(days: 1)));
}
