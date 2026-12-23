import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show Hmac, sha256;
import 'package:flutter/foundation.dart'
    show compute, kDebugMode, visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'secure_session_storage.dart' show kAppSecureStorage;

/// LUS (Local Unlock Session) - Desbloqueo local con passphrase.
///
/// Maneja la derivación PBKDF2-HMAC-SHA256 del verificador de la contraseña.
/// Guarda sólo: salt, hash verificador y parámetros de derivación.
/// 
/// NOTA: Objetivo futuro es migrar a Argon2id (m=64MB, t=2, p=1).
/// 
/// La misma contraseña se usa para:
/// 1. Login remoto con Supabase Auth (primer acceso online)
/// 2. Desbloqueo local offline (verificación LUS)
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
  /// La guardaban las versiones que derivaban una clave para cifrar. No se
  /// cifra (mobile#146): solo se borra.
  static const _kEncKey = 'lus_enc_key_v1';

  /// Quién activó los datos de desbloqueo (id y correo).
  static const _kOwner = 'lus_owner_v1';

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

  /// Cambia la contraseña LUS.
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
  }

  /// Limpia todos los datos LUS (logout completo).
  Future<void> clear() async {
    // El verificador primero: si algo falla después, ya no queda provisionado.
    for (final key in const [
      _kVerifier,
      _kSalt,
      _kParams,
      _kEncKey,
      _kOwner,
    ]) {
      await _delete(key);
    }
  }

  /// En iOS el borrado filtra por accesibilidad y las versiones anteriores
  /// guardaban con otra: sin filtro se borran todas.
  Future<void> _delete(String key) => storage.delete(
    key: key,
    iOptions: const IOSOptions(accessibility: null),
  );

  /// Anota de quién son los datos de desbloqueo, para que sin sesión el
  /// trabajo quede a su nombre (mobile#146).
  Future<void> saveOwner({required String userId, required String email}) =>
      storage.write(
        key: _kOwner,
        value: jsonEncode({'id': userId, 'email': _normalized(email)}),
      );

  /// El id de quien activó el desbloqueo con [email]; `null` si no se sabe o
  /// es de otro correo.
  Future<String?> ownerIdFor(String email) async {
    final raw = await storage.read(key: _kOwner);
    if (raw == null) return null;
    try {
      final owner = jsonDecode(raw);
      if (owner is! Map || owner['email'] != _normalized(email)) return null;
      final id = owner['id'];
      return id is String && id.isNotEmpty ? id : null;
    } on FormatException {
      return null;
    }
  }

  static String _normalized(String email) => email.trim().toLowerCase();

  /// Borra de los teléfonos que ya la tienen la clave que se derivaba para
  /// cifrar. El verificador de la contraseña no se toca.
  Future<void> purgeEncryptionKey() => _delete(_kEncKey);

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
