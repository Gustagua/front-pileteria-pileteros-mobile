import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import '../../../infra/storage/adapters/adapters.dart';
import '../auth_datasource.dart';

/// Implementación de AuthLocalDataSource usando Hive y secure storage.
class AuthLocalDataSourceImpl implements AuthLocalDataSource {
  AuthLocalDataSourceImpl({
    required Box<SessionModel> sessionBox,
    required Box<WorkerProfileModel> profileBox,
    required Box<dynamic> configBox,
    required FlutterSecureStorage secureStorage,
  })  : _sessionBox = sessionBox,
        _profileBox = profileBox,
        _configBox = configBox,
        _secureStorage = secureStorage;

  final Box<SessionModel> _sessionBox;
  final Box<WorkerProfileModel> _profileBox;
  final Box<dynamic> _configBox; // Para roles/cuentas como strings
  final FlutterSecureStorage _secureStorage;

  static const _sessionKey = 'current_session';
  static const _profileKey = 'current_profile';
  static const _rolesKey = 'user_roles';
  static const _cuentasKey = 'user_cuentas';
  static const _secureTokenKey = 'refresh_token';

  @override
  Future<void> saveSession(AuthSession session) async {
    // Guardar token de refresh en secure storage
    await _secureStorage.write(
      key: _secureTokenKey,
      value: session.refreshToken,
    );

    // Guardar resto de sesión en Hive
    final model = SessionModel(
      userId: session.userId,
      email: session.email,
      accessToken: session.accessToken,
      expiresAt: session.expiresAt,
    );
    await _sessionBox.put(_sessionKey, model);
  }

  @override
  Future<AuthSession?> getSession() async {
    final model = _sessionBox.get(_sessionKey);
    if (model == null) return null;

    final refreshToken = await _secureStorage.read(key: _secureTokenKey);
    if (refreshToken == null) return null;

    // Asegurar que los campos requeridos no son null
    final accessToken = model.accessToken;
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

  @override
  Future<void> clearSession() async {
    await _sessionBox.delete(_sessionKey);
    await _secureStorage.delete(key: _secureTokenKey);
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
  Future<void> clearAll() async {
    await _sessionBox.clear();
    await _profileBox.clear();
    await _configBox.delete(_rolesKey);
    await _configBox.delete(_cuentasKey);
    // Solo borrar nuestra clave, no deleteAll() — otras claves en SecureStorage
    // (LUS: lus_salt_v1, lus_verifier_v1, lus_enc_key_v1, etc.) NO son
    // propiedad de este datasource y deben sobrevivir el cierre de sesión
    // para que el login offline siga funcionando.
    await _secureStorage.delete(key: _secureTokenKey);
  }
}
