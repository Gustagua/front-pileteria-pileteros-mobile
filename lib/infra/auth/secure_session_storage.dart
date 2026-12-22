// lib/infra/auth/secure_session_storage.dart
//
// Dónde guarda la sesión el SDK de Supabase: `flutter_secure_storage` en vez de
// `SharedPreferences`, que la deja en claro (mobile#134).

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// El almacenamiento seguro de la app, para la sesión del SDK, la copia de la
/// app y el desbloqueo sin conexión (`LusKeyService`). No crear otro con otras
/// opciones: en Android una llamada cifrada mueve las entradas de todos. En iOS `first_unlock` deja leerlo con el teléfono bloqueado (después del
/// primer desbloqueo), que es lo que necesita el envío en segundo plano.
const kAppSecureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(encryptedSharedPreferences: true),
  iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
);

/// [LocalStorage] del SDK sobre el almacenamiento seguro.
///
/// Las versiones anteriores dejaban la sesión en claro en `SharedPreferences`
/// (misma clave). Mientras esa copia exista, es la que vale: se pasa al
/// almacenamiento seguro y recién se borra cuando la nueva se pudo leer. Si no
/// se puede, sigue valiendo (con los tokens al día, para no cerrar la sesión) y
/// se reintenta en la próxima lectura o escritura.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage({
    required this.persistSessionKey,
    required FlutterSecureStorage secureStorage,
    LoggerPort logger = const NullLogger(),
  }) : _secureStorage = secureStorage,
       _logger = logger;

  factory SecureSessionStorage.forUrl(
    String supabaseUrl, {
    required FlutterSecureStorage secureStorage,
    LoggerPort logger = const NullLogger(),
  }) => SecureSessionStorage(
    persistSessionKey: keyForUrl(supabaseUrl),
    secureStorage: secureStorage,
    logger: logger,
  );

  /// La clave con la que el SDK guarda la sesión cuando no se le pasa un
  /// `localStorage` propio (`Supabase.initialize`). Tiene que ser la misma para
  /// encontrar la sesión de la versión anterior.
  static String keyForUrl(String supabaseUrl) =>
      'sb-${Uri.parse(supabaseUrl).host.split('.').first}-auth-token';

  final String persistSessionKey;
  final FlutterSecureStorage _secureStorage;
  final LoggerPort _logger;

  /// El SDK escribe y borra sin esperar la operación anterior: se encadenan
  /// para que no se pisen.
  Future<void> _queue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  // Ni `initialize` ni las lecturas pueden lanzar: harían fallar el arranque.

  @override
  Future<void> initialize() async {
    await accessToken();
  }

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  /// La sesión guardada (el JSON completo que arma el SDK) o `null`.
  @override
  Future<String?> accessToken() => _serialized(() async {
    final plain = await _readPlain();
    if (plain != null) {
      await _moveToSecure(plain);
      return plain;
    }
    try {
      return await _secureStorage.read(key: persistSessionKey);
    } catch (e) {
      _log('read', e);
      return null;
    }
  });

  @override
  Future<void> persistSession(String persistSessionString) =>
      _serialized(() async {
        if (await _readPlain() != null) {
          await _moveToSecure(persistSessionString);
        } else {
          await _secureStorage.write(
            key: persistSessionKey,
            value: persistSessionString,
          );
        }
      });

  /// Borra las dos copias, aunque una falle.
  @override
  Future<void> removePersistedSession() => _serialized(() async {
    try {
      await _secureStorage.delete(key: persistSessionKey);
    } finally {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(persistSessionKey);
    }
  });

  /// En iOS el llavero sobrevive a desinstalar la app; `SharedPreferences`, no.
  /// Si la app no tiene sesión propia, la del SDK que quedó en el almacenamiento
  /// seguro es de una instalación anterior y se descarta. La copia en claro no
  /// se toca: es la de una actualización, que todavía hay que migrar.
  Future<void> discardOrphan({required bool isAppSignedIn}) async {
    if (isAppSignedIn) return;
    await _serialized(() async {
      if (await _readPlain() != null) return;
      try {
        await _secureStorage.delete(key: persistSessionKey);
      } catch (e) {
        _log('discard_orphan', e);
      }
    });
  }

  Future<String?> _readPlain() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.getString(persistSessionKey);
    } catch (e) {
      _log('read_plain', e);
      return null;
    }
  }

  /// Guarda [session] en el almacenamiento seguro y borra la copia en claro,
  /// solo si la nueva se pudo leer. Si no, la copia en claro queda con
  /// [session]: con un refresh token ya usado el servidor cerraría la sesión.
  Future<void> _moveToSecure(String session) async {
    final preferences = await SharedPreferences.getInstance();
    try {
      await _secureStorage.write(key: persistSessionKey, value: session);
      if (await _secureStorage.read(key: persistSessionKey) != session) {
        throw StateError('la copia segura no se pudo leer');
      }
      if (!await preferences.remove(persistSessionKey)) {
        throw StateError('no se pudo borrar la copia anterior');
      }
    } catch (e) {
      _log('migrate', e);
      try {
        await preferences.setString(persistSessionKey, session);
      } catch (e) {
        _log('keep_plain', e);
      }
    }
  }

  /// Solo el tipo del error: el mensaje nunca debe arrastrar un token.
  void _log(String operation, Object error) {
    _logger.warn(
      'Sesión: falló el almacenamiento',
      ctx: {
        'event': 'secure_session_storage_error',
        'operation': operation,
        'error_type': error.runtimeType.toString(),
      },
    );
  }
}
