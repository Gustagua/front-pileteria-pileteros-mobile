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
  // Claves del viejo «worker token» (un secreto de 90 días que emitía el
  // servidor). El cliente ya no lo usa: solo se las conoce para borrarlas de
  // los teléfonos que lo guardaron (SYNC-27).
  static const String _legacyWorkerTokenKey = 'worker_token';
  static const String _legacyWorkerTokenExpiresAtKey = 'worker_token_expires_at';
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
    // Un login nuevo no deja el viejo «worker token» de otra versión.
    await _box!.delete(_legacyWorkerTokenKey);
    await _box!.delete(_legacyWorkerTokenExpiresAtKey);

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

  /// Borra el «worker token» que dejaron versiones anteriores de la app (un
  /// secreto de 90 días que el cliente ya no usa). No toca el resto de las
  /// credenciales. Es idempotente: sin nada guardado, no hace nada.
  static Future<void> purgeLegacyWorkerToken() async {
    await initialize();
    final box = _box!;
    if (!box.containsKey(_legacyWorkerTokenKey) &&
        !box.containsKey(_legacyWorkerTokenExpiresAtKey)) {
      return;
    }
    await box.delete(_legacyWorkerTokenKey);
    await box.delete(_legacyWorkerTokenExpiresAtKey);
    await box.flush();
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
