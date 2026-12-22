import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show Hmac, sha256;
import 'package:flutter/foundation.dart'
    show compute, kDebugMode, visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'secure_session_storage.dart' show kAppSecureStorage;

/// LUS (Local Unlock Session) - Desbloqueo local con passphrase.
///
/// Maneja derivación PBKDF2-HMAC-SHA256 y HKDF para cifrado local.
/// Guarda sólo: salt, hash verificador y parámetros de derivación.
/// 
/// NOTA: Objetivo futuro es migrar a Argon2id (m=64MB, t=2, p=1).
/// 
/// La misma contraseña se usa para:
/// 1. Login remoto con Supabase Auth (primer acceso online)
/// 2. Desbloqueo local offline (verificación LUS)
/// 3. Derivación de clave para cifrar Hive boxes
class LusKeyService {
  static final LusKeyService _instance = LusKeyService.withStorage(
    kAppSecureStorage,
  );
  factory LusKeyService() => _instance;

  @visibleForTesting
  LusKeyService.withStorage(this.storage);

  /// El mismo almacenamiento que la sesión (`kAppSecureStorage`). Con otras
  /// opciones, en Android no se ven las entradas que la sesión movió a las
  /// preferencias cifradas (mobile#139).
  @visibleForTesting
  final FlutterSecureStorage storage;
  
  // Keys en SecureStorage
  static const _kSalt = 'lus_salt_v1';
  static const _kVerifier = 'lus_verifier_v1';
  static const _kParams = 'lus_params_v1';
  static const _kEncKey = 'lus_enc_key_v1';

  // Parámetros de derivación (PBKDF2 actual → Argon2id futuro)
  static const int _hashLen = 32; // bytes
  static const int _saltLen = 16;
  // En debug: iteraciones bajas para desarrollo rápido
  // En release: 120k iteraciones para seguridad
  static const int _pbkdf2Iterations = kDebugMode ? 1000 : 120000;

  /// Verifica si LUS ya está provisionado (primer login completado).
  Future<bool> isProvisioned() async {
    final v = await storage.read(key: _kVerifier);
    return v != null;
  }

  /// Provisiona LUS con la contraseña del usuario.
  /// 
  /// Se llama una sola vez tras el primer login remoto exitoso.
  /// Idempotente: si ya está provisionado, no hace nada.
  Future<void> provision(String password) async {
    if (await isProvisioned()) return;
    await _write(password);
  }

  /// Reemplaza lo guardado por [password]. Se llama cuando el servidor la acaba
  /// de aceptar: lo que hubiera puede ser de otra contraseña o de otra cuenta.
  Future<void> replace(String password) async {
    await clear();
    await _write(password);
  }

  /// El verificador va al final: es lo que marca el LUS como provisionado, así
  /// una escritura que falla a mitad no deja datos a medias en uso.
  Future<void> _write(String password) async {
    final salt = _randomBytes(_saltLen);
    final hash = await _derive(password, salt);

    await storage.write(key: _kSalt, value: base64UrlEncode(salt));
    await storage.write(
      key: _kParams,
      value: jsonEncode({
        'alg': 'PBKDF2-HMAC-SHA256',
        'iter': _pbkdf2Iterations,
        'hlen': _hashLen,
      }),
    );

    // Derivar clave de cifrado con HKDF
    final encKey = _hkdf(hash, utf8.encode('GPG-HIVE-v1'));
    await storage.write(key: _kEncKey, value: base64UrlEncode(encKey));
    await storage.write(key: _kVerifier, value: base64UrlEncode(hash));
  }

  /// Verifica la contraseña contra el hash almacenado.
  /// 
  /// Retorna true si la contraseña es correcta.
  /// Usado para desbloqueo offline.
  Future<bool> verify(String password) async {
    final saltB64 = await storage.read(key: _kSalt);
    final verifierB64 = await storage.read(key: _kVerifier);
    if (saltB64 == null || verifierB64 == null) return false;
    
    final salt = base64Url.decode(saltB64);
    final expected = base64Url.decode(verifierB64);
    final hash = await _derive(password, salt);
    
    return _constTimeEquals(hash, expected);
  }

  /// Obtiene la clave de cifrado derivada de la contraseña.
  /// 
  /// Lanza excepción si la contraseña es incorrecta.
  /// Usado para abrir Hive boxes cifradas.
  Future<List<int>> getEncryptionKey(String password) async {
    final ok = await verify(password);
    if (!ok) throw Exception('Contraseña inválida');

    // Intentar obtener clave cacheada
    final encKeyB64 = await storage.read(key: _kEncKey);
    if (encKeyB64 != null) return base64Url.decode(encKeyB64);

    // Re-derivar si no está cacheada
    final salt = base64Url.decode((await storage.read(key: _kSalt))!);
    final hash = await _derive(password, salt);
    final encKey = _hkdf(hash, utf8.encode('GPG-HIVE-v1'));
    await storage.write(key: _kEncKey, value: base64UrlEncode(encKey));
    
    return encKey;
  }

  /// Cambia la contraseña LUS.
  /// 
  /// NOTA: Requiere re-cifrar todas las boxes Hive.
  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    if (!await verify(oldPassword)) {
      throw Exception('Contraseña anterior inválida');
    }

    final salt = _randomBytes(_saltLen);
    final hash = await _derive(newPassword, salt);
    
    await storage.write(key: _kSalt, value: base64UrlEncode(salt));
    await storage.write(key: _kVerifier, value: base64UrlEncode(hash));
    
    final encKey = _hkdf(hash, utf8.encode('GPG-HIVE-v1'));
    await storage.write(key: _kEncKey, value: base64UrlEncode(encKey));
  }

  /// Limpia todos los datos LUS (logout completo).
  Future<void> clear() async {
    // El verificador primero: si algo falla después, ya no queda provisionado.
    for (final key in const [_kVerifier, _kSalt, _kParams, _kEncKey]) {
      // En iOS el borrado filtra por accesibilidad y las versiones anteriores
      // guardaban con otra: sin filtro se borran todas.
      await storage.delete(
        key: key,
        iOptions: const IOSOptions(accessibility: null),
      );
    }
  }

  // ===== Helpers para uso en isolates (sin plugins) =====

  /// Lee parámetros de derivación para uso en isolate.
  Future<LusDerivationParams> readDerivationParams() async {
    final saltB64 = await storage.read(key: _kSalt);
    final verifierB64 = await storage.read(key: _kVerifier);
    if (saltB64 == null || verifierB64 == null) {
      throw StateError('LUS no provisionado');
    }
    return LusDerivationParams(
      salt: base64Url.decode(saltB64),
      verifier: base64Url.decode(verifierB64),
      iterations: _pbkdf2Iterations,
      hashLen: _hashLen,
    );
  }

  /// Intenta leer la clave de cifrado cacheada.
  Future<List<int>?> tryGetCachedEncKey() async {
    final encKeyB64 = await storage.read(key: _kEncKey);
    return encKeyB64 != null ? base64Url.decode(encKeyB64) : null;
  }

  /// Verifica contraseña en memoria (para isolates).
  static bool verifyPasswordMemory({
    required String password,
    required List<int> salt,
    required List<int> expectedVerifier,
    required int iterations,
    required int hashLen,
  }) {
    final hash = _pbkdf2Static(password, salt, iterations, hashLen);
    return _constTimeEqualsStatic(hash, expectedVerifier);
  }

  /// Deriva clave de cifrado en memoria (para isolates).
  static List<int> deriveEncKeyMemory({
    required String password,
    required List<int> salt,
    required int iterations,
    required int hashLen,
  }) {
    final hash = _pbkdf2Static(password, salt, iterations, hashLen);
    return _hkdfStatic(hash, utf8.encode('GPG-HIVE-v1'));
  }

  // ===== Implementación privada =====

  /// Deriva hash usando compute() para no bloquear UI thread.
  Future<List<int>> _derive(String password, List<int> salt) async {
    // Ejecutar PBKDF2 en isolate para no bloquear UI
    return compute(
      _pbkdf2InIsolate,
      _Pbkdf2Params(
        password: password,
        salt: salt,
        iterations: _pbkdf2Iterations,
        hashLen: _hashLen,
      ),
    );
  }

  /// Función top-level para compute()
  static List<int> _pbkdf2InIsolate(_Pbkdf2Params params) {
    return _pbkdf2Static(
      params.password,
      params.salt,
      params.iterations,
      params.hashLen,
    );
  }

  static List<int> _pbkdf2Static(
    String password,
    List<int> salt,
    int iterations,
    int hashLen,
  ) {
    final pwBytes = utf8.encode(password);
    final blocks = (hashLen / 32).ceil();
    final out = <int>[];
    
    for (var block = 1; block <= blocks; block++) {
      final hmac = Hmac(sha256, pwBytes);
      final u1 = hmac.convert([...salt, ..._int32BE(block)]).bytes;
      var uPrev = u1;
      var t = List<int>.from(u1);
      
      for (var i = 1; i < iterations; i++) {
        uPrev = hmac.convert(uPrev).bytes;
        for (var j = 0; j < t.length; j++) {
          t[j] ^= uPrev[j];
        }
      }
      out.addAll(t);
    }
    return out.sublist(0, hashLen);
  }

  List<int> _randomBytes(int len) {
    final r = Random.secure();
    return List.generate(len, (_) => r.nextInt(256));
  }

  List<int> _hkdf(List<int> ikm, List<int> info, {List<int>? salt}) {
    return _hkdfStatic(ikm, info, salt: salt);
  }

  static List<int> _hkdfStatic(List<int> ikm, List<int> info, {List<int>? salt}) {
    final effectiveSalt = salt ?? List<int>.filled(32, 0);
    final prk = Hmac(sha256, effectiveSalt).convert(ikm).bytes;
    final okm = <int>[];
    List<int> previous = [];
    var counter = 1;
    
    while (okm.length < 32) {
      final h = Hmac(sha256, prk).convert([...previous, ...info, counter]);
      previous = h.bytes;
      okm.addAll(previous);
      counter++;
    }
    return okm.sublist(0, 32);
  }

  static List<int> _int32BE(int i) => [
    (i >> 24) & 0xff,
    (i >> 16) & 0xff,
    (i >> 8) & 0xff,
    i & 0xff,
  ];

  bool _constTimeEquals(List<int> a, List<int> b) {
    return _constTimeEqualsStatic(a, b);
  }

  static bool _constTimeEqualsStatic(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// Parámetros de derivación para uso en isolates.
class LusDerivationParams {
  final List<int> salt;
  final List<int> verifier;
  final int iterations;
  final int hashLen;

  const LusDerivationParams({
    required this.salt,
    required this.verifier,
    required this.iterations,
    required this.hashLen,
  });
}

/// Parámetros para compute() de PBKDF2.
class _Pbkdf2Params {
  final String password;
  final List<int> salt;
  final int iterations;
  final int hashLen;

  const _Pbkdf2Params({
    required this.password,
    required this.salt,
    required this.iterations,
    required this.hashLen,
  });
}
