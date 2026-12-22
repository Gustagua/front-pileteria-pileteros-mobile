import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import '../../../infra/logging/logger_port.dart';
import '../../../infra/storage/adapters/adapters.dart';
import '../auth_datasource.dart';

/// Implementación de AuthLocalDataSource usando Hive y secure storage.
///
/// Los tokens van solo al almacenamiento seguro; el box de la sesión guarda lo
/// demás. Las versiones anteriores dejaban el access token en el box: se migra
/// en la primera lectura, sin cerrar la sesión (mobile#134).
class AuthLocalDataSourceImpl implements AuthLocalDataSource {
  AuthLocalDataSourceImpl({
    required Box<SessionModel> sessionBox,
    required Box<WorkerProfileModel> profileBox,
    required Box<dynamic> configBox,
    required FlutterSecureStorage secureStorage,
    Future<void> Function()? removeSdkSession,
    LoggerPort logger = const NullLogger(),
  })  : _sessionBox = sessionBox,
        _profileBox = profileBox,
        _configBox = configBox,
        _secureStorage = secureStorage,
        _removeSdkSession = removeSdkSession,
        _logger = logger;

  final Box<SessionModel> _sessionBox;
  final Box<WorkerProfileModel> _profileBox;
  final Box<dynamic> _configBox; // Para roles/cuentas como strings
  final FlutterSecureStorage _secureStorage;

  /// Borra la sesión que guarda el SDK, para que cerrar sesión no deje copias.
  final Future<void> Function()? _removeSdkSession;
  final LoggerPort _logger;

  /// Si ya se compactó el box en este arranque.
  bool _isPurged = false;

  /// Guardar, leer (que puede migrar) y borrar la sesión van de a uno: una
  /// migración a medias no puede pisar tokens nuevos ni revivir una sesión
  /// cerrada.
  Future<void> _queue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static const _sessionKey = 'current_session';
  static const _profileKey = 'current_profile';
  static const _rolesKey = 'user_roles';
  static const _cuentasKey = 'user_cuentas';
  static const _secureTokenKey = 'refresh_token';
  static const _secureAccessTokenKey = 'access_token';

  /// Si la app tiene una sesión propia guardada.
  bool get hasStoredSession => _sessionBox.containsKey(_sessionKey);

  @override
  Future<void> saveSession(AuthSession session) =>
      _serialized(() => _saveSession(session));

  Future<void> _saveSession(AuthSession session) async {
    await _secureStorage.write(
      key: _secureTokenKey,
      value: session.refreshToken,
    );
    await _secureStorage.write(
      key: _secureAccessTokenKey,
      value: session.accessToken,
    );

    final previous = _sessionBox.get(_sessionKey);

    // Guardar resto de sesión en Hive, sin tokens
    final model = SessionModel(
      userId: session.userId,
      email: session.email,
      expiresAt: session.expiresAt,
    );
    await _sessionBox.put(_sessionKey, model);
    if (previous != null && _hasTokens(previous)) await _compact();
  }

  @override
  Future<AuthSession?> getSession() => _serialized(_getSession);

  Future<AuthSession?> _getSession() async {
    // Hive agrega al archivo y no pisa: compactar saca los tokens de los
    // registros viejos, también si una compactación anterior quedó a medias.
    if (!_isPurged) _isPurged = await _compact();

    final model = _sessionBox.get(_sessionKey);
    if (model == null) return null;

    final String? accessToken;
    final String? refreshToken;
    if (_hasTokens(model)) {
      (accessToken, refreshToken) = await _migrateTokens(model);
    } else {
      refreshToken = await _secureStorage.read(key: _secureTokenKey);
      accessToken = await _secureStorage.read(key: _secureAccessTokenKey);
    }
    if (refreshToken == null) return null;

    // Asegurar que los campos requeridos no son null
    final email = model.email;
    final expiresAt = model.expiresAt;

    if (accessToken == null || email == null || expiresAt == null) {
      return null;
    }

    return AuthSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      userId: model.userId,
      email: email,
      expiresAt: expiresAt,
    );
  }

  static bool _hasTokens(SessionModel model) =>
      model.accessToken != null || model.refreshToken != null;

  /// Pasa al almacenamiento seguro los tokens que [model] tiene en el box, y los
  /// saca del box recién cuando se pudieron leer de allá. Si falla, quedan como
  /// estaban (la sesión sigue abierta) y se reintenta en la próxima lectura.
  Future<(String?, String?)> _migrateTokens(SessionModel model) async {
    final storedRefresh = await _secureStorage.read(key: _secureTokenKey);
    final refreshToken = storedRefresh ?? model.refreshToken;
    var accessToken = model.accessToken;
    try {
      if (accessToken != null) {
        await _writeAndCheck(_secureAccessTokenKey, accessToken);
      } else {
        accessToken = await _secureStorage.read(key: _secureAccessTokenKey);
      }
      if (storedRefresh == null && refreshToken != null) {
        await _writeAndCheck(_secureTokenKey, refreshToken);
      }
      await _sessionBox.put(
        _sessionKey,
        SessionModel(
          userId: model.userId,
          email: model.email,
          expiresAt: model.expiresAt,
          lastActivityAt: model.lastActivityAt,
          deviceId: model.deviceId,
          schemaVersion: model.schemaVersion,
        ),
      );
      await _compact();
    } catch (e) {
      _logger.warn('Sesión: no se pudieron migrar los tokens', ctx: {
        'event': 'session_token_migration_failed',
        'error_type': e.runtimeType.toString(),
      });
    }
    return (accessToken, refreshToken);
  }

  Future<void> _writeAndCheck(String key, String value) async {
    await _secureStorage.write(key: key, value: value);
    if (await _secureStorage.read(key: key) != value) {
      throw StateError('la copia segura no se pudo leer');
    }
  }

  /// `false` si no se pudo (se reintenta).
  Future<bool> _compact() async {
    try {
      await _sessionBox.compact();
      return true;
    } catch (e) {
      _logger.warn('Sesión: no se pudo compactar el box', ctx: {
        'event': 'session_box_compact_failed',
        'error_type': e.runtimeType.toString(),
      });
      return false;
    }
  }

  @override
  Future<void> clearSession() => _serialized(() async {
    await _sessionBox.delete(_sessionKey);
    await _compact();
    await _removeTokens();
  });

  /// Borra todas las copias de los tokens; si una falla, sigue con las demás y
  /// lanza el primer error.
  Future<void> _removeTokens() async {
    Object? failure;
    StackTrace? failureTrace;
    for (final remove in <Future<void> Function()>[
      () => _secureStorage.delete(key: _secureTokenKey),
      () => _secureStorage.delete(key: _secureAccessTokenKey),
      ?_removeSdkSession,
    ]) {
      try {
        await remove();
      } catch (e, st) {
        failure ??= e;
        failureTrace ??= st;
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure, failureTrace!);
  }

  @override
  Future<void> saveProfile(WorkerProfile profile) async {
    final model = WorkerProfileModel.fromEntity(profile);
    await _profileBox.put(_profileKey, model);
  }

  @override
  Future<WorkerProfile?> getProfile() async {
    final model = _profileBox.get(_profileKey);
    return model?.toEntity();
  }

  @override
  Future<void> saveRoles(List<Role> roles) async {
    // Guardar roles serializados en configBox
    // Formato: id|codigo|nombre|activo;id|codigo|nombre|activo;...
    final rolesStr = roles.map((r) => '${r.id}|${r.codigo}|${r.nombre}|${r.activo}').join(';');
    await _configBox.put(_rolesKey, rolesStr);
  }

  @override
  Future<List<Role>> getRoles() async {
    final rolesStr = _configBox.get(_rolesKey);
    if (rolesStr == null || rolesStr is! String || rolesStr.isEmpty) {
      return [];
    }

    final now = DateTime.now();
    return rolesStr.split(';').map((r) {
      final parts = r.split('|');
      return Role(
        id: int.tryParse(parts[0]) ?? 0,
        codigo: parts.length > 1 ? parts[1] : '',
        nombre: parts.length > 2 ? parts[2] : '',
        activo: parts.length > 3 ? parts[3] == 'true' : true,
        createdAt: now,
        updatedAt: now,
      );
    }).toList();
  }

  @override
  Future<void> saveCuentas(List<String> cuentaIds) async {
    await _configBox.put(_cuentasKey, cuentaIds.join(','));
  }

  @override
  Future<List<String>> getCuentas() async {
    final cuentasStr = _configBox.get(_cuentasKey);
    if (cuentasStr == null || cuentasStr is! String || cuentasStr.isEmpty) {
      return [];
    }
    return cuentasStr.split(',');
  }

  @override
  Future<void> clearAll() => _serialized(_clearAll);

  Future<void> _clearAll() async {
    await _sessionBox.clear();
    await _profileBox.clear();
    await _configBox.delete(_rolesKey);
    await _configBox.delete(_cuentasKey);
    // Solo borrar nuestras claves, no deleteAll() — otras claves en
    // SecureStorage (LUS: lus_salt_v1, lus_verifier_v1, lus_enc_key_v1, etc.)
    // NO son propiedad de este datasource y deben sobrevivir el cierre de
    // sesión para que el login offline siga funcionando.
    await _removeTokens();
  }
}
