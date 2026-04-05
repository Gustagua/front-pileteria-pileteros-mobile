import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show EnvironmentConfig;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthException, Supabase;

import '../../domain/core/result.dart';
import '../../domain/repositories/auth_repository.dart';
import '../../infra/logging/logger_port.dart';
import '../../infra/storage/worker_auth_storage.dart';
import '../datasources/auth_datasource.dart';

/// Implementación de AuthRepository.
class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl({
    required AuthLocalDataSource localDataSource,
    required LoggerPort logger,
    AuthRemoteDataSource? remoteDataSource,
  })  : _localDataSource = localDataSource,
        _logger = logger,
        _remoteDataSource = remoteDataSource;

  final LoggerPort _logger;

  final AuthLocalDataSource _localDataSource;
  final AuthRemoteDataSource? _remoteDataSource;

  final _authStateController = StreamController<AuthUser?>.broadcast();

  // Caché del userId para acceso síncrono
  String? _cachedUserId;

  StreamSubscription<dynamic>? _authStateSub;

  @override
  String? get currentUserId {
    if (_cachedUserId != null) return _cachedUserId;
    // Fallback: leer directamente del SDK si el caché no se pobló aún
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId != null) _cachedUserId = userId;
      return userId;
    } catch (_) {
      return null;
    }
  }

  /// Escucha cambios de auth del SDK (incluido auto-refresh) y sincroniza
  /// los tokens al WorkerAuthStorage para que los workers de background
  /// siempre tengan tokens frescos.
  ///
  /// También detecta sesión inválida (signedOut, token refresh sin sesión)
  /// y emite null en [watchAuthState] para que la UI fuerce re-login.
  @override
  void startTokenSync() {
    _authStateSub?.cancel();
    _authStateSub =
        Supabase.instance.client.auth.onAuthStateChange.listen((data) async {
      // Sesión cerrada por el SDK (revocada, expirada irrecuperable)
      if (data.event == AuthChangeEvent.signedOut) {
        _logger.warn('Auth SDK: signedOut detectado, forzando re-login');
        await _handleSessionLost();
        return;
      }

      if (data.event == AuthChangeEvent.tokenRefreshed) {
        final session = data.session;
        if (session == null) {
          _logger.warn('Auth SDK: tokenRefreshed con session null');
          await _handleSessionLost();
          return;
        }
        try {
          // No sobrescribir refreshToken si viene null - preservar el existente
          final currentCreds = await WorkerAuthStorage.getCredentials();
          final refreshToken = session.refreshToken ?? currentCreds?.refreshToken;

          if (refreshToken == null) {
            _logger.warn('Token sync: no refreshToken disponible', ctx: {
              'event': 'token_sync_skip',
            });
            return;
          }

          await WorkerAuthStorage.updateTokens(
            accessToken: session.accessToken,
            refreshToken: refreshToken,
            expiresAt: DateTime.fromMillisecondsSinceEpoch(
              (session.expiresAt ?? 0) * 1000,
            ),
          );
          _logger.debug('Token sync: worker tokens actualizados', ctx: {
            'event': 'token_sync_success',
          });
        } catch (e) {
          _logger.warn('Token sync: error actualizando worker tokens', ctx: {
            'error': e.toString(),
          });
        }
      }
    });
    _logger.debug('Token sync listener started');
  }

  /// Maneja la pérdida de sesión: limpia datos locales y notifica la UI.
  Future<void> _handleSessionLost() async {
    try {
      await _localDataSource.clearAll();
    } catch (e) {
      _logger.warn('Error limpiando datos locales en session lost', ctx: {
        'error': e.toString(),
      });
    }
    _cachedUserId = null;
    _authStateController.add(null);
  }

  @override
  Future<Result<AuthUser?, Failure>> getCurrentUser() async {
    try {
      final session = await _localDataSource.getSession();
      if (session == null) {
        _cachedUserId = null;
        return const Result.success(null);
      }

      // Actualizar caché
      _cachedUserId = session.userId;

      // Verificar si el token está expirado
      if (session.isExpired) {
        // Intentar refrescar
        final refreshResult = await refreshToken();
        if (refreshResult.isFailure) {
          await _localDataSource.clearAll();
          _cachedUserId = null;
          _authStateController.add(null);
          return const Result.success(null);
        }
      }

      final profile = await _localDataSource.getProfile();
      final roles = await _localDataSource.getRoles();
      final cuentas = await _localDataSource.getCuentas();

      if (profile == null) {
        return const Result.success(null);
      }

      final user = AuthUser(
        id: session.userId,
        email: session.email,
        profile: profile,
        roles: roles,
        cuentasAsignadas: cuentas,
      );

      return Result.success(user);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<bool> isAuthenticated() async {
    // Primero verificar si hay sesión local guardada
    final session = await _localDataSource.getSession();
    if (session != null && !session.isExpired) {
      _cachedUserId = session.userId;
      _logger.debug('isAuthenticated: userId cacheado', ctx: {
        'userId': session.userId.substring(0, 8),
      });
      return true;
    }

    // Si hay sesión pero expirada, aún podemos considerar autenticado
    // si tenemos perfil local (para modo offline con LUS)
    if (session != null) {
      _cachedUserId = session.userId;
      _logger.debug('isAuthenticated: sesión expirada pero con perfil', ctx: {
        'userId': session.userId.substring(0, 8),
      });
      final profile = await _localDataSource.getProfile();
      return profile != null;
    }

    _logger.debug('isAuthenticated: sin sesión');
    return false;
  }

  @override
  Stream<AuthUser?> watchAuthState() => _authStateController.stream;

  @override
  Future<Result<AuthUser, Failure>> signInWithEmail({
    required String email,
    required String password,
  }) async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      final t0 = DateTime.now();
      
      // Login en Supabase
      _logger.debug('signInWithEmail: iniciando login remoto', ctx: {'step': 1});
      final session = await _remoteDataSource!.signInWithEmail(
        email: email,
        password: password,
      );
      _logger.debug('signInWithEmail: login exitoso', ctx: {
        'step': 2,
        'user_id': session.userId,
        'elapsed_ms': DateTime.now().difference(t0).inMilliseconds,
      });

      // Obtener perfil y roles
      _logger.debug('signInWithEmail: obteniendo perfil', ctx: {'step': 3});
      final profile = await _remoteDataSource!.fetchWorkerProfile(session.userId);
      _logger.debug('signInWithEmail: perfil obtenido', ctx: {
        'step': 4,
        'nombre': profile?.nombre,
        'elapsed_ms': DateTime.now().difference(t0).inMilliseconds,
      });
      if (profile == null) {
        _logger.warn('signInWithEmail: perfil no encontrado', ctx: {'user_id': session.userId});
        return const Result.failure(AuthFailure(message: 'Perfil no encontrado'));
      }

      _logger.debug('signInWithEmail: obteniendo roles', ctx: {'step': 5});
      final roles = await _remoteDataSource!.fetchUserRoles(session.userId);
      _logger.debug('signInWithEmail: roles obtenidos', ctx: {
        'step': 6,
        'count': roles.length,
        'elapsed_ms': DateTime.now().difference(t0).inMilliseconds,
      });
      
      _logger.debug('signInWithEmail: obteniendo cuentas', ctx: {'step': 7});
      final cuentas = await _remoteDataSource!.fetchUserCuentas(session.userId);
      _logger.debug('signInWithEmail: cuentas obtenidas', ctx: {
        'step': 8,
        'count': cuentas.length,
        'elapsed_ms': DateTime.now().difference(t0).inMilliseconds,
      });

      // Guardar localmente
      _logger.debug('signInWithEmail: guardando datos locales', ctx: {'step': 9});
      await _localDataSource.saveSession(session);
      await _localDataSource.saveProfile(profile);
      await _localDataSource.saveRoles(roles);
      await _localDataSource.saveCuentas(cuentas);

      // Guardar credenciales para workers en background (solo tokens)
      await WorkerAuthStorage.saveCredentials(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
        userId: session.userId,
        expiresAt: session.expiresAt,
        supabaseUrl: EnvironmentConfig.supabaseUrl,
        supabaseAnonKey: EnvironmentConfig.supabaseAnonKey,
      );

      // Cachear userId para acceso síncrono
      _cachedUserId = session.userId;
      _logger.debug('signInWithEmail: datos guardados', ctx: {
        'step': 10,
        'elapsed_ms': DateTime.now().difference(t0).inMilliseconds,
      });

      final user = AuthUser(
        id: session.userId,
        email: email,
        profile: profile,
        roles: roles,
        cuentasAsignadas: cuentas,
      );

      _authStateController.add(user);
      return Result.success(user);
    } on AuthException catch (e) {
      _logger.warn('signInWithEmail: AuthException', ctx: {
        'code': e.code,
        'message': e.message,
      });
      return Result.failure(AuthFailure(
        message: _parseAuthError(e),
        code: e.code,
      ));
    } catch (e) {
      _logger.error('signInWithEmail: error inesperado', ctx: {
        'error': e.toString(),
      });
      return Result.failure(AuthFailure(message: _parseGenericError(e)));
    }
  }

  /// Convierte errores de AuthException a mensajes amigables.
  String _parseAuthError(AuthException e) {
    final msg = e.message.toLowerCase();
    final code = e.code?.toLowerCase() ?? '';

    // Credenciales inválidas
    if (code == 'invalid_credentials' ||
        msg.contains('invalid login') ||
        msg.contains('invalid credentials')) {
      return 'Email o contraseña incorrectos';
    }

    // Email no confirmado
    if (msg.contains('email not confirmed')) {
      return 'Email no confirmado. Revisa tu bandeja de entrada';
    }

    // Usuario no encontrado
    if (msg.contains('user not found')) {
      return 'No existe una cuenta con este email';
    }

    // Demasiados intentos
    if (msg.contains('too many requests') || msg.contains('rate limit')) {
      return 'Demasiados intentos. Espera unos minutos';
    }

    // Sesión expirada
    if (msg.contains('session expired') || msg.contains('refresh token')) {
      return 'Sesión expirada. Ingresa tus credenciales nuevamente';
    }

    // Error genérico de auth
    return 'Error de autenticación. Intenta nuevamente';
  }

  /// Convierte errores genéricos a mensajes amigables.
  String _parseGenericError(Object e) {
    final msg = e.toString().toLowerCase();

    // Sin conexión a internet
    if (msg.contains('socketexception') ||
        msg.contains('failed host lookup') ||
        msg.contains('network is unreachable') ||
        msg.contains('connection refused')) {
      return 'Sin conexión a internet';
    }

    // Timeout
    if (msg.contains('timeout') || msg.contains('timed out')) {
      return 'La conexión tardó demasiado. Verifica tu internet';
    }

    // Error de servidor
    if (msg.contains('500') ||
        msg.contains('502') ||
        msg.contains('503') ||
        msg.contains('internal server')) {
      return 'El servidor no está disponible. Intenta más tarde';
    }

    // Error de certificado SSL
    if (msg.contains('certificate') || msg.contains('handshake')) {
      return 'Error de seguridad en la conexión';
    }

    // Error desconocido
    return 'Ocurrió un error inesperado';
  }

  @override
  Future<Result<void, Failure>> signOut() async {
    try {
      // Cerrar sesión remota si hay conexión
      if (_remoteDataSource != null) {
        try {
          await _remoteDataSource!.signOut();
        } catch (_) {
          // Ignorar errores de red en signOut
        }
      }

      // Limpiar datos locales
      await _localDataSource.clearAll();
      await WorkerAuthStorage.clearCredentials();
      _cachedUserId = null;
      _authStateController.add(null);

      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> resetPassword(String email) async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      await _remoteDataSource!.resetPassword(email);
      return const Result.success(null);
    } catch (e) {
      return Result.failure(AuthFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      await _remoteDataSource!.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      return const Result.success(null);
    } catch (e) {
      return Result.failure(AuthFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> refreshToken() async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      final newSession = await _remoteDataSource!.refreshToken();
      await _localDataSource.saveSession(newSession);
      
      // Actualizar credenciales para workers
      await WorkerAuthStorage.updateTokens(
        accessToken: newSession.accessToken,
        refreshToken: newSession.refreshToken,
        expiresAt: newSession.expiresAt,
      );
      
      return const Result.success(null);
    } catch (e) {
      return Result.failure(AuthFailure(message: e.toString()));
    }
  }

  @override
  Future<bool> ensureValidSdkSession() async {
    // 1. Si el SDK ya tiene sesión, estamos bien
    final currentSession = Supabase.instance.client.auth.currentSession;
    if (currentSession != null) {
      _logger.debug('ensureValidSdkSession: SDK session presente');
      return true;
    }

    // 2. SDK sin sesión. Intentar recuperar desde WorkerAuthStorage
    //    (el worker puede tener un refresh token más nuevo por rotación)
    _logger.warn('ensureValidSdkSession: SDK session null, intentando recovery');

    try {
      final workerCreds = await WorkerAuthStorage.getCredentials();
      if (workerCreds != null && workerCreds.refreshToken.isNotEmpty) {
        _logger.debug('ensureValidSdkSession: usando worker refresh token');
        await Supabase.instance.client.auth
            .setSession(workerCreds.refreshToken);

        final restoredSession =
            Supabase.instance.client.auth.currentSession;
        if (restoredSession != null) {
          _logger.info(
              'ensureValidSdkSession: sesión SDK recuperada desde worker token');
          // Sincronizar tokens frescos de vuelta al worker storage
          await WorkerAuthStorage.updateTokens(
            accessToken: restoredSession.accessToken,
            refreshToken:
                restoredSession.refreshToken ?? workerCreds.refreshToken,
            expiresAt: DateTime.fromMillisecondsSinceEpoch(
              (restoredSession.expiresAt ?? 0) * 1000,
            ),
          );
          return true;
        }
      }
    } catch (e) {
      _logger.warn('ensureValidSdkSession: recovery falló', ctx: {
        'error': e.toString(),
      });
    }

    // 3. No se pudo recuperar
    _logger.warn('ensureValidSdkSession: sin sesión SDK válida');
    return false;
  }

  @override
  Future<String?> getAccessToken() async {
    final session = await _localDataSource.getSession();
    return session?.accessToken;
  }

  void dispose() {
    _authStateSub?.cancel();
    _authStateController.close();
  }
}
