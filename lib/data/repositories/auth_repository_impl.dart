import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart'
    show
        AuthService,
        AuthState,
        AuthStateReason,
        EnvironmentConfig,
        WorkerAccessToken,
        WorkerTokenClient,
        WorkerTokenException;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthException, Supabase;

import '../../domain/core/result.dart';
import '../../domain/repositories/auth_repository.dart';
import '../../infra/auth/auth_error_classifier.dart';
import '../../infra/auth/lus_key_service.dart';
import '../../infra/logging/logger_port.dart';
import '../../infra/storage/worker_auth_storage.dart';
import '../datasources/auth_datasource.dart';

/// Resultado del intento de recovery vía worker token.
enum _RecoveryResult {
  /// Recovery exitoso, sesión restaurada.
  success,

  /// Recovery falló por error transitorio (red, timeout, etc).
  transientFailure,

  /// Recovery falló por error permanente (worker token revocado/inválido).
  permanentFailure,
}

/// Implementación de AuthRepository.
class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl({
    required AuthLocalDataSource localDataSource,
    required LoggerPort logger,
    AuthRemoteDataSource? remoteDataSource,
    AuthService? authService,
    WorkerTokenClient? workerTokenClient,
  })  : _localDataSource = localDataSource,
        _logger = logger,
        _remoteDataSource = remoteDataSource,
        _authService = authService ?? AuthService(),
        _workerTokenClient = workerTokenClient ?? WorkerTokenClient();

  final LoggerPort _logger;

  final AuthLocalDataSource _localDataSource;
  final AuthRemoteDataSource? _remoteDataSource;
  final AuthService _authService;
  final WorkerTokenClient _workerTokenClient;

  final _authStateController = StreamController<AuthUser?>.broadcast();
  final _syncStateController = StreamController<AuthState>.broadcast();
  AuthState _currentSyncState = AuthState.synced;
  AuthStateReason _currentSyncStateReason = AuthStateReason.noSession;

  // Caché del userId para acceso síncrono
  String? _cachedUserId;

  // Último userId conocido desde una lectura verificada de Hive.
  // No se limpia en _hardSignOut() para sobrevivir el breve período de
  // transición entre signedOut y la navegación al login.
  String? _lastKnownUserId;

  StreamSubscription<dynamic>? _authStateSub;

  /// Timer que dispara la re-canje del worker token antes de que el access
  /// token actual expire. El access token es un JWT firmado (no tiene
  /// refresh_token), así que la única forma de extender la sesión es
  /// volver a llamar `exchange-worker-token` mientras el worker_token siga
  /// vigente.
  Timer? _accessTokenRenewalTimer;

  /// Margen antes de la expiración del access token para disparar la
  /// renovación. Lo suficientemente grande para tolerar variaciones de
  /// reloj y latencia del exchange, lo suficientemente chico para no
  /// renovar innecesariamente.
  static const Duration _accessTokenRenewalLead = Duration(minutes: 5);

  @override
  String? get currentUserId {
    if (_cachedUserId != null) return _cachedUserId;
    // Fallback 1: SDK de Supabase (rápido, sin red)
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId != null) {
        _cachedUserId = userId;
        return userId;
      }
    } catch (e) {
      // El SDK puede no estar listo; se sigue con el último id conocido.
      _logger.warn('Auth SDK: no se pudo leer el usuario actual', ctx: {
        'error': e.toString(),
      });
    }
    // Fallback 2: último userId leído desde Hive. Sobrevive eventos signedOut
    // del SDK para evitar vaciar pileteroId durante la ventana de reconexión.
    return _lastKnownUserId;
  }

  /// Escucha cambios de auth del SDK (incluido auto-refresh) y sincroniza
  /// los tokens al WorkerAuthStorage para que los workers de background
  /// siempre tengan tokens frescos.
  ///
  /// **Diseño nuevo (offline-first):** ante un evento `signedOut` o
  /// `tokenRefreshed` con sesión null, NO se limpia local inmediatamente.
  /// Primero se intenta recovery vía worker token (si está disponible).
  /// Solo se transiciona a [AuthState.signedOut] si:
  ///   - el usuario hizo signOut explícito, o
  ///   - el recovery falla con error permanente (worker token revocado).
  /// En errores transitorios (red, timeout) se transiciona a
  /// [AuthState.unsynced] preservando perfil/roles locales.
  @override
  void startTokenSync() {
    _authStateSub?.cancel();
    _authStateSub =
        Supabase.instance.client.auth.onAuthStateChange.listen((data) async {
      // Sesión cerrada por el SDK (revocada, expirada irrecuperable)
      if (data.event == AuthChangeEvent.signedOut) {
        _logger.warn('Auth SDK: signedOut detectado, intentando recovery');
        await _handleSessionLossWithRecovery(
          reason: AuthStateReason.sdkSignedOut,
        );
        return;
      }

      if (data.event == AuthChangeEvent.tokenRefreshed) {
        final session = data.session;
        if (session == null) {
          _logger.warn(
            'Auth SDK: tokenRefreshed con session null, intentando recovery',
          );
          await _handleSessionLossWithRecovery(
            reason: AuthStateReason.refreshTransientFailure,
          );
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
          _emitSyncState(AuthState.synced, AuthStateReason.refreshSuccess);
        } catch (e) {
          _logger.warn('Token sync: error actualizando worker tokens', ctx: {
            'error': e.toString(),
          });
        }
      }
    });
    _logger.debug('Token sync listener started');
  }

  /// Camino central para manejar pérdida de sesión: PRIMERO intenta recovery.
  ///
  /// Recovery flow:
  ///   1. Si hay worker token guardado → intentar canjearlo y restaurar SDK.
  ///   2. Si recovery exitoso → emitir [AuthState.synced].
  ///   3. Si recovery falla con error permanente (worker token revocado) →
  ///      [AuthState.unsynced] con reason workerTokenRevoked (NO signedOut).
  ///   4. Si recovery falla con error transitorio → [AuthState.unsynced].
  Future<void> _handleSessionLossWithRecovery({
    required AuthStateReason reason,
  }) async {
    final recoveryResult = await _attemptRecovery();

    if (recoveryResult == _RecoveryResult.success) {
      _logger.info('Sesión recuperada vía worker token', ctx: {
        'reason': reason.name,
      });
      _emitSyncState(AuthState.synced, AuthStateReason.workerTokenRecovery);
      return;
    }

    // Recovery falló. Decidir entre unsynced (mantener offline) o signedOut
    // (forzar re-login). Solo forzamos signedOut si el usuario hizo logout
    // explícito o el refresh fue rechazado explícitamente por el servidor.
    // Worker token revocado → unsynced con indicador especial para UI.
    final shouldForceSignOut = reason == AuthStateReason.refreshRejected ||
        reason == AuthStateReason.userSignOut;

    if (shouldForceSignOut || recoveryResult == _RecoveryResult.permanentFailure) {
      // Worker token explícitamente revocado por el servidor o signOut voluntario
      // → el servidor rechazó la sesión de forma definitiva, re-login obligatorio.
      if (recoveryResult == _RecoveryResult.permanentFailure) {
        _logger.warn(
          'Worker token revocado por el servidor, forzando re-login',
          ctx: {'reason': reason.name},
        );
      }
      await _hardSignOut();
      _emitSyncState(
        AuthState.signedOut,
        recoveryResult == _RecoveryResult.permanentFailure
            ? AuthStateReason.workerTokenRevoked
            : reason,
      );
    } else {
      // Error transitorio → modo offline normal.
      _logger.warn(
        'Recovery falló pero podría ser transitorio. Manteniendo modo offline.',
        ctx: {'reason': reason.name},
      );
      _emitSyncState(AuthState.unsynced, reason);
    }
  }

  /// Intenta recuperar la sesión usando el worker token.
  ///
  /// El access token devuelto es un JWT firmado (stateless), así que no
  /// hay `refresh_token` ni session row asociada en el SDK. Lo inyectamos
  /// como header global del cliente HTTP y programamos el timer de
  /// auto-renovación para re-canjear el worker_token antes de la
  /// expiración (1h).
  ///
  /// Limitación documentada: `Supabase.instance.client.auth.currentSession`
  /// queda `null` después de un recovery. Los callers deben preferir
  /// `AuthRepository.currentUserId` antes que leer directo del SDK.
  Future<_RecoveryResult> _attemptRecovery() async {
    try {
      final workerStored = await WorkerAuthStorage.getWorkerToken();
      if (workerStored == null || workerStored.isExpired) {
        _logger.debug('Recovery: no worker token disponible o expirado');
        return _RecoveryResult.transientFailure;
      }

      final exchanged = await _workerTokenClient.exchangeWorkerToken(
        workerToken: workerStored.token,
      );

      _applyWorkerAccessToken(exchanged);
      return _RecoveryResult.success;
    } on WorkerTokenException catch (e) {
      _logger.warn('Recovery: WorkerTokenException', ctx: {
        'status': e.statusCode,
        'permanent': e.isPermanent,
      });
      if (e.isPermanent) {
        // Token revocado/inválido — limpiar para que no se vuelva a intentar.
        await WorkerAuthStorage.clearWorkerToken();
        return _RecoveryResult.permanentFailure;
      }
      return _RecoveryResult.transientFailure;
    } catch (e) {
      _logger.warn('Recovery: error inesperado', ctx: {'error': e.toString()});
      return _RecoveryResult.transientFailure;
    }
  }

  /// Aplica un access token recién canjeado:
  ///   1. Inyecta `Authorization` global en el SDK.
  ///   2. Actualiza el caché de userId.
  ///   3. Programa el timer de auto-renovación pre-expiración.
  void _applyWorkerAccessToken(WorkerAccessToken token) {
    Supabase.instance.client.headers['Authorization'] =
        'Bearer ${token.accessToken}';
    _cachedUserId = token.userId;
    _lastKnownUserId = token.userId;
    _scheduleAccessTokenRenewal(token.expiresAt);
  }

  /// Programa la renovación silenciosa del access token.
  ///
  /// Como el JWT no tiene refresh_token, la única forma de extender la
  /// sesión sin re-login es volver a llamar `exchange-worker-token`
  /// mientras el `worker_token` (90 días) siga vivo. Disparamos
  /// [_accessTokenRenewalLead] antes de la expiración para tolerar
  /// latencia del exchange y variación de reloj.
  void _scheduleAccessTokenRenewal(DateTime expiresAt) {
    _accessTokenRenewalTimer?.cancel();
    final renewAt = expiresAt.subtract(_accessTokenRenewalLead);
    final delay = renewAt.difference(DateTime.now());
    if (delay.isNegative || delay == Duration.zero) {
      // El access token ya está dentro del margen — re-canjear ya.
      unawaited(_renewAccessTokenSilently());
      return;
    }
    _accessTokenRenewalTimer = Timer(delay, _renewAccessTokenSilently);
    _logger.debug('Access token renewal scheduled', ctx: {
      'fires_in_seconds': delay.inSeconds,
      'expires_at': expiresAt.toIso8601String(),
    });
  }

  Future<void> _renewAccessTokenSilently() async {
    try {
      final result = await _attemptRecovery();
      if (result != _RecoveryResult.success) {
        // Recovery falló (worker_token revocado/expirado o red caída).
        // Reintentar en 1 minuto sin escalar — el listener de
        // onAuthStateChange manejará el caso terminal si Supabase rechaza.
        _logger.warn(
          'Access token renewal failed, reintentando en 60s',
        );
        _accessTokenRenewalTimer?.cancel();
        _accessTokenRenewalTimer = Timer(
          const Duration(minutes: 1),
          _renewAccessTokenSilently,
        );
      }
    } catch (e) {
      _logger.warn('Access token renewal threw', ctx: {'error': e.toString()});
    }
  }

  /// Limpia toda la sesión local. Solo se invoca en signOut explícito o
  /// cuando estamos seguros de que la sesión es irrecuperable.
  Future<void> _hardSignOut() async {
    try {
      await _localDataSource.clearAll();
      await WorkerAuthStorage.clearCredentials();
    } catch (e) {
      _logger.warn('Error limpiando datos locales en hard signOut', ctx: {
        'error': e.toString(),
      });
    }
    _accessTokenRenewalTimer?.cancel();
    _accessTokenRenewalTimer = null;
    _cachedUserId = null;
    _authStateController.add(null);
  }

  /// Emite un cambio de estado, evitando duplicados.
  void _emitSyncState(AuthState state, AuthStateReason reason) {
    if (_currentSyncState == state && _currentSyncStateReason == reason) return;
    final previous = _currentSyncState;
    _currentSyncState = state;
    _currentSyncStateReason = reason;
    _logger.info('AuthState change', ctx: {
      'from': previous.name,
      'to': state.name,
      'reason': reason.name,
    });
    _syncStateController.add(state);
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
      _lastKnownUserId = session.userId;

      // Verificar si el token está expirado
      if (session.isExpired) {
        // Intentar refrescar
        final refreshResult = await refreshToken();
        if (refreshResult.isFailure) {
          // Solo un rechazo explícito del servidor cierra la sesión. Sin red
          // (o ante cualquier otro error que no sea un rechazo) la copia local
          // vencida no se toca: el piletero sigue trabajando sin conexión y la
          // sesión se renueva cuando haya señal (D-30).
          if (refreshResult.error is AuthFailure) {
            await _localDataSource.clearAll();
            _cachedUserId = null;
            _authStateController.add(null);
            return const Result.success(null);
          }
          _logger.warn(
            'getCurrentUser: no se pudo renovar la sesión, se conserva la '
            'local',
            ctx: {'failure': refreshResult.error.runtimeType.toString()},
          );
          _emitSyncState(
            AuthState.unsynced,
            AuthStateReason.refreshTransientFailure,
          );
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
      _lastKnownUserId = session.userId;
      _logger.debug('isAuthenticated: userId cacheado', ctx: {
        'userId': session.userId.substring(0, 8),
      });
      return true;
    }

    // Si hay sesión pero expirada, aún podemos considerar autenticado
    // si tenemos perfil local (para modo offline con LUS)
    if (session != null) {
      _cachedUserId = session.userId;
      _lastKnownUserId = session.userId;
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
  Stream<AuthState> watchSyncState() => _syncStateController.stream;

  @override
  AuthState get syncState => _currentSyncState;

  @override
  AuthStateReason get syncStateReason => _currentSyncStateReason;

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
      final session = await _remoteDataSource.signInWithEmail(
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
      final profile = await _remoteDataSource.fetchWorkerProfile(session.userId);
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
      final roles = await _remoteDataSource.fetchUserRoles(session.userId);
      _logger.debug('signInWithEmail: roles obtenidos', ctx: {
        'step': 6,
        'count': roles.length,
        'elapsed_ms': DateTime.now().difference(t0).inMilliseconds,
      });
      
      _logger.debug('signInWithEmail: obteniendo cuentas', ctx: {'step': 7});
      final cuentas = await _remoteDataSource.fetchUserCuentas(session.userId);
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

      // Emitir worker token dedicado (best-effort: no bloqueamos login si
      // la edge function no responde — fallback al refresh token compartido).
      unawaited(_issueWorkerTokenInBackground(userJwt: session.accessToken));

      // Cachear userId para acceso síncrono
      _cachedUserId = session.userId;
      _lastKnownUserId = session.userId;
      _emitSyncState(AuthState.synced, AuthStateReason.signInSuccess);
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
          await _remoteDataSource.signOut();
        } catch (_) {
          // Ignorar errores de red en signOut
        }
      }

      // Limpiar datos locales + worker token
      await _hardSignOut();

      // En signOut explícito, limpiar LUS también para que el próximo
      // usuario que use el dispositivo pueda provisionar su propia contraseña.
      // Nota: _hardSignOut() NO limpia LUS por diseño (lo preserva para
      // cierres de sesión involuntarios como token revocado).
      await LusKeyService().clear();

      _emitSyncState(AuthState.signedOut, AuthStateReason.userSignOut);

      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  /// Emite un worker token best-effort después del login. Si la edge
  /// function no responde, se reintenta en el próximo login.
  Future<void> _issueWorkerTokenInBackground({
    required String userJwt,
  }) async {
    try {
      final issued = await _workerTokenClient.issueWorkerToken(
        userJwt: userJwt,
        deviceLabel: 'GPG Mobile worker',
      );
      await WorkerAuthStorage.saveWorkerToken(
        workerToken: issued.workerToken,
        expiresAt: issued.expiresAt,
      );
      _logger.info('Worker token emitido y guardado', ctx: {
        'token_id': issued.tokenId,
        'expires_at': issued.expiresAt.toIso8601String(),
      });
    } on WorkerTokenException catch (e) {
      _logger.warn(
        'No se pudo emitir worker token (continuando con fallback legacy)',
        ctx: {'status': e.statusCode, 'message': e.message},
      );
    } catch (e) {
      _logger.warn(
        'Error inesperado emitiendo worker token (continuando)',
        ctx: {'error': e.toString()},
      );
    }
  }

  @override
  Future<Result<void, Failure>> resetPassword(String email) async {
    if (_remoteDataSource == null) {
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      await _remoteDataSource.resetPassword(email);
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
      await _remoteDataSource.changePassword(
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
      final newSession = await _remoteDataSource.refreshToken();
      await _localDataSource.saveSession(newSession);

      // Actualizar credenciales para workers
      await WorkerAuthStorage.updateTokens(
        accessToken: newSession.accessToken,
        refreshToken: newSession.refreshToken,
        expiresAt: newSession.expiresAt,
      );

      _emitSyncState(AuthState.synced, AuthStateReason.refreshSuccess);
      return const Result.success(null);
    } catch (e) {
      // Sin red no es un rechazo: no se confunde con una sesión inválida.
      if (isNetworkAuthFailure(e)) {
        _logger.warn('refreshToken: sin conexión con el servidor de auth', ctx: {
          'error': e.toString(),
        });
        return Result.failure(NetworkFailure(message: e.toString()));
      }
      // Solo un rechazo explícito del servidor es un `AuthFailure` (el único
      // que cierra la sesión). `AuthSessionMissingException` (el SDK sin
      // sesión tras un arranque en frío sin red) y cualquier otro error no lo
      // son: no se pudo preguntar.
      if (isExplicitAuthRejection(e)) {
        return Result.failure(AuthFailure(message: e.toString()));
      }
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<bool> refreshSilently() async {
    // Estrategia: primero recovery vía worker token (no requiere red al
    // SDK del main app, no consume refresh token), luego fallback al
    // refreshSession del SDK.
    final recovered = await _attemptRecovery();
    if (recovered == _RecoveryResult.success) {
      _emitSyncState(AuthState.synced, AuthStateReason.workerTokenRecovery);
      return true;
    }

    // Fallback: refresh normal del SDK con mutex.
    try {
      final session = await _authService.refreshSilently();
      if (session != null) {
        await WorkerAuthStorage.updateTokens(
          accessToken: session.accessToken,
          refreshToken: session.refreshToken,
          expiresAt: session.expiresAt,
        );
        _emitSyncState(AuthState.synced, AuthStateReason.refreshSuccess);
        return true;
      }
      _emitSyncState(
        AuthState.unsynced,
        AuthStateReason.refreshTransientFailure,
      );
      return false;
    } on AuthException catch (e) {
      // Solo un rechazo explícito del servidor cierra la sesión. Sin red, con
      // el servidor caído o con el SDK sin sesión en memoria (arranque en
      // frío sin señal: `AuthSessionMissingException`) no se pudo preguntar:
      // modo offline, sin cerrar la sesión ni borrar nada (D-30).
      if (!isExplicitAuthRejection(e)) {
        _emitSyncState(
          AuthState.unsynced,
          AuthStateReason.refreshTransientFailure,
        );
        return false;
      }
      // Rechazo explícito del servidor (`AuthApiException`) → re-login.
      _emitSyncState(AuthState.signedOut, AuthStateReason.refreshRejected);
      await _hardSignOut();
      return false;
    } catch (_) {
      _emitSyncState(
        AuthState.unsynced,
        AuthStateReason.refreshTransientFailure,
      );
      return false;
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
    _syncStateController.close();
    _workerTokenClient.dispose();
  }
}
