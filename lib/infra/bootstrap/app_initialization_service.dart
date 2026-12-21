import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:firebase_core/firebase_core.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/constants/workmanager_ids.dart';
import '../../core/service_locator.dart';
import '../../infra/notifications/notification_service.dart';
import '../../infra/notifications/push_notification_service.dart';
import '../../infra/notifications/worker_notification_service.dart';
import '../auth/lus_key_service.dart';
import '../sync/foreground/app_upload_foreground_service.dart';
import '../storage/encrypted_hive_service.dart';

/// Servicio de inicialización de la app.
///
/// Maneja el bootstrap ordenado de servicios críticos:
/// 1. Supabase client (para auth remoto)
/// 2. Hive adapters + boxes mínimas para login
/// 3. LUS verification (offline unlock)
/// 4. Servicios de background (sync, queue)
///
/// Diseñado para arranque rápido: inicializa solo lo mínimo para
/// mostrar login, el resto se carga en background o on-demand.
class AppInitializationService {
  static final AppInitializationService _instance =
      AppInitializationService._internal();
  factory AppInitializationService() => _instance;
  AppInitializationService._internal();

  // ══════════════════════════════════════════════════════════════════════════
  // STATE FLAGS
  // ══════════════════════════════════════════════════════════════════════════

  bool _supabaseLoaded = false;
  bool _serviceLocatorLoaded = false;
  bool _lusProvisioned = false;
  bool _lusUnlocked = false;
  bool _backgroundServicesStarted = false;
  
  // Flags de carga diferida
  bool _catalogHomeReady = false;
  bool _catalogReportFormReady = false;
  
  // Control de procesos
  bool _isInitializing = false;
  Future<void>? _initFuture;
  
  // Future para esperar catálogos (se crea al iniciar carga en background)
  Future<void>? _catalogSyncFuture;
  bool _catalogSyncStarted = false;

  // ══════════════════════════════════════════════════════════════════════════
  // GETTERS
  // ══════════════════════════════════════════════════════════════════════════

  bool get isSupabaseLoaded => _supabaseLoaded;
  bool get isServiceLocatorLoaded => _serviceLocatorLoaded;
  bool get isLusProvisioned => _lusProvisioned;
  bool get isLusUnlocked => _lusUnlocked;
  bool get isBackgroundServicesStarted => _backgroundServicesStarted;
  bool get isCatalogHomeReady => _catalogHomeReady;
  bool get isCatalogReportFormReady => _catalogReportFormReady;
  bool get isCatalogSyncStarted => _catalogSyncStarted;

  /// Future del último sync de catálogos disparado en background.
  /// `null` si no hay sync en curso. Usado por ViewModels para refrescar
  /// la UI cuando termina el delta-sync.
  Future<void>? get catalogSyncFuture => _catalogSyncFuture;
  
  /// Indica si la inicialización crítica está completa.
  bool get isCriticalReady => _supabaseLoaded && _serviceLocatorLoaded;

  // ══════════════════════════════════════════════════════════════════════════
  // INITIALIZATION
  // ══════════════════════════════════════════════════════════════════════════

  /// Inicia la carga mínima para llegar al login.
  ///
  /// Este método es idempotente: múltiples llamadas esperan el mismo Future.
  /// Se llama desde main() antes de runApp().
  Future<void> initMinimalForLogin() async {
    if (_initFuture != null) return _initFuture!;
    if (_isInitializing) return;
    
    _isInitializing = true;
    _initFuture = _doInitMinimalForLogin();
    
    try {
      await _initFuture;
    } finally {
      _isInitializing = false;
    }
  }

  Future<void> _doInitMinimalForLogin() async {
    final t0 = DateTime.now();

    try {
      // 1. Service Locator primero (inicializa Hive críticos + logger)
      await sl.init();
      _serviceLocatorLoaded = true;

      sl.logger.info('AppInit: start', ctx: {'event': 'app_init_start'});

      // 2. Inicializar en paralelo: Firebase + Supabase + DateFormat + Notificaciones
      await Future.wait([
        _initializeFirebase(),
        _initializeSupabase(),
        initializeDateFormatting('es'),
        _initNotifications(),
      ]);

      // 3. Inicializar push notifications (requiere Firebase)
      await _initPushNotifications();

      // 4. Check LUS provisioned
      _lusProvisioned = await LusKeyService().isProvisioned();
      sl.logger.debug('LUS provisioned: $_lusProvisioned');

      final elapsed = DateTime.now().difference(t0).inMilliseconds;
      sl.logger.info('AppInit: ready for login', ctx: {
        'event': 'app_init_login_ready',
        'duration_ms': elapsed,
        'lus_provisioned': _lusProvisioned,
      });
    } catch (e, st) {
      // Logger might not be available if init failed early
      if (_serviceLocatorLoaded) {
        sl.logger.error('AppInit: failed', ctx: {
          'event': 'app_init_error',
          'error': e.toString(),
        });
      } else {
        // Fallback to print if logger not ready
        // ignore: avoid_print
        print('[AppInit] FATAL: $e\n$st');
      }
      rethrow;
    }
  }

  /// Inicializa notificaciones locales (fire-and-forget errors).
  Future<void> _initNotifications() async {
    try {
      await NotificationService.instance.initialize();
      // Una corrida anterior pudo dejar el servicio de envío vivo: sin motor
      // detrás, su notificación diría «Enviando» sin enviar nada.
      await AppUploadForegroundService.instance(
        logger: sl.logger,
      ).stopLeftover();
      // También inicializar servicio de notificaciones de cola.
      // El retry handler se registra más tarde, en _startBackgroundServices,
      // cuando sl.backgroundSync ya está vivo (el handler también cubre el
      // cold-start tap si la app fue lanzada desde la notif).
      await WorkerNotificationService.initialize();
    } catch (e) {
      // No es crítico, continuar sin notificaciones
      if (_serviceLocatorLoaded) {
        sl.logger.warn('Notifications init failed', ctx: {'error': e.toString()});
      }
    }
  }

  /// Inicializa Firebase Core.
  Future<void> _initializeFirebase() async {
    try {
      await Firebase.initializeApp();
      sl.logger.info('Firebase initialized successfully', ctx: {
        'event': 'firebase_init_success',
      });
    } catch (e) {
      // Ya inicializado (hot reload, etc)
      if (e.toString().contains('already initialized')) {
        sl.logger.debug('Firebase already initialized (hot reload)');
        return;
      }

      // Error crítico: loguear y continuar en modo degradado
      sl.logger.error('Firebase initialization FAILED - continuing without push', ctx: {
        'event': 'firebase_init_error',
        'error': e.toString(),
        'impact': 'Push notifications will be disabled',
      });

      // NO relanzar - continuar sin Firebase (degraded mode)
      // La app puede funcionar sin push notifications
    }
  }

  /// Inicializa push notifications (Firebase Messaging).
  Future<void> _initPushNotifications() async {
    try {
      // Verificar que Firebase esté disponible primero
      if (Firebase.apps.isEmpty) {
        sl.logger.warn('Cannot initialize push notifications: Firebase not initialized', ctx: {
          'event': 'push_init_skipped',
          'reason': 'firebase_unavailable',
        });
        return;
      }

      await PushNotificationService.instance.initialize();
      sl.logger.info('Push notifications initialized successfully', ctx: {
        'event': 'push_init_success',
      });
    } catch (e) {
      // No es crítico, continuar sin push
      if (_serviceLocatorLoaded) {
        sl.logger.warn('Push notifications init failed - continuing without push', ctx: {
          'event': 'push_init_error',
          'error': e.toString(),
          'impact': 'Push notifications will not work',
        });
      }
    }
  }

  /// Verifica si el usuario está autenticado.
  ///
  /// Llamar después de initMinimalForLogin().
  Future<bool> checkAuthStatus() async {
    if (!_serviceLocatorLoaded) {
      throw StateError('ServiceLocator not initialized. Call initMinimalForLogin first.');
    }
    return sl.authRepository.isAuthenticated();
  }

  /// Inicializa boxes diferidos y servicios para Home.
  ///
  /// Llamar después del login exitoso.
  Future<void> initForHome() async {
    if (!_serviceLocatorLoaded) {
      throw StateError('ServiceLocator not initialized. Call initMinimalForLogin first.');
    }
    
    final t0 = DateTime.now();
    sl.logger.debug('AppInit: preparing for Home...');

    // Asegurar que el userId esté cacheado (puede no estarlo en login offline-first)
    if (sl.authRepository.currentUserId == null) {
      await sl.authRepository.isAuthenticated();
    }

    // Inicializar boxes diferidos
    await sl.initDeferredBoxes();
    
    // Inicializar notificaciones (ya tenemos userId del auth check previo)
    await _initNotificationSync();

    // Sincronizar tokens del SDK al WorkerAuthStorage para background workers
    sl.authRepository.startTokenSync();

    final elapsed = DateTime.now().difference(t0).inMilliseconds;
    sl.logger.info('AppInit: ready for Home', ctx: {
      'event': 'app_init_home_ready',
      'duration_ms': elapsed,
    });
  }

  /// Inicializa Supabase con la configuración del entorno actual.
  Future<void> _initializeSupabase() async {
    if (_supabaseLoaded) return;

    final t0 = DateTime.now();
    final keyFormat = EnvironmentConfig.isPublishableKey ? 'publishable (sb_*)' : 'JWT (eyJ...)';
    sl.logger.info('Initializing Supabase...', ctx: {
      'event': 'supabase_init_start',
      'url': EnvironmentConfig.supabaseUrl,
      'key_format': keyFormat,
    });

    try {
      await Supabase.initialize(
        url: EnvironmentConfig.supabaseUrl,
        anonKey: EnvironmentConfig.supabaseAnonKey,
      );
      _supabaseLoaded = true;

      final elapsed = DateTime.now().difference(t0).inMilliseconds;
      sl.logger.info('Supabase initialized successfully', ctx: {
        'event': 'supabase_init_success',
        'duration_ms': elapsed,
      });
    } catch (e) {
      // Ya inicializado (hot reload, etc)
      if (e.toString().contains('already initialized')) {
        _supabaseLoaded = true;
        sl.logger.debug('Supabase already initialized (hot reload)');
      } else {
        // Error crítico - loguear y relanzar
        sl.logger.error('Supabase initialization FAILED', ctx: {
          'event': 'supabase_init_error',
          'error': e.toString(),
          'url': EnvironmentConfig.supabaseUrl,
          'impact': 'App cannot function without Supabase',
        });
        rethrow;
      }
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LUS OPERATIONS
  // ══════════════════════════════════════════════════════════════════════════

  /// Provisiona LUS tras primer login remoto exitoso.
  ///
  /// Idempotente: no hace nada si ya está provisionado.
  Future<void> provisionLUS(String password) async {
    if (_lusProvisioned) return;
    
    await LusKeyService().provision(password);
    _lusProvisioned = true;
    
    sl.logger.info('LUS provisioned', ctx: {'event': 'lus_provisioned'});
  }

  /// Verifica y desbloquea LUS (abre boxes cifradas).
  ///
  /// Retorna true si el desbloqueo fue exitoso.
  Future<bool> unlockLUS(String password) async {
    if (!_lusProvisioned) return false;
    if (_lusUnlocked) return true;

    final t0 = DateTime.now();
    
    // Verificar password
    final ok = await LusKeyService().verify(password);
    if (!ok) return false;

    // Derivar clave y abrir boxes cifradas
    await _unlockAfterVerified(password);
    
    final elapsed = DateTime.now().difference(t0).inMilliseconds;
    sl.logger.info('LUS unlocked', ctx: {
      'event': 'lus_unlocked',
      'duration_ms': elapsed,
    });
    
    return true;
  }

  /// Inicia el desbloqueo de LUS en background (no bloquea UI).
  ///
  /// Útil para desbloquear después de navegar a Home.
  void startUnlockLUSBackground(String password, {bool skipVerify = false}) {
    if (!_lusProvisioned || _lusUnlocked) return;
    
    unawaited(_doUnlockLUSBackground(password, skipVerify: skipVerify));
  }

  Future<void> _doUnlockLUSBackground(
    String password, {
    bool skipVerify = false,
  }) async {
    try {
      if (!skipVerify) {
        final ok = await LusKeyService().verify(password);
        if (!ok) return;
      }
      await _unlockAfterVerified(password);
    } on StateError catch (e) {
      // LUS fue limpiado (signOut) mientras se desbloqueaba en background
      sl.logger.debug('LUS unlock abortado: $e');
    } catch (e, st) {
      // Cualquier otra excepción debe loguearse explícitamente — si no, en
      // iOS release se pierde el rastro y los workers nunca se inician.
      sl.logger.error('LUS unlock background falló', ctx: {
        'event': 'lus_unlock_bg_error',
        'error': e.toString(),
        'stack': st.toString(),
      });
    }
  }

  Future<void> _unlockAfterVerified(String password) async {
    if (_lusUnlocked) return;

    final t0 = DateTime.now();
    sl.logger.debug('Unlocking encrypted boxes...');

    // Derivar clave fuera del main isolate para no bloquear UI
    final encKey = await _deriveEncKeyOffMainIsolate(password);

    // Abrir boxes cifradas
    final encryptedService = EncryptedHiveService();
    await encryptedService.openEncryptedBoxes(encKey);

    _lusUnlocked = true;

    final elapsed = DateTime.now().difference(t0).inMilliseconds;
    sl.logger.debug('Encrypted boxes opened in ${elapsed}ms');

    // Iniciar servicios de background
    await _startBackgroundServices(encKey);
  }

  /// Deriva la clave de cifrado en un isolate separado.
  Future<List<int>> _deriveEncKeyOffMainIsolate(String password) async {
    final params = await LusKeyService().readDerivationParams();
    
    final encKey = await Isolate.run(() {
      // Verificar primero (redundante pero seguro)
      final ok = LusKeyService.verifyPasswordMemory(
        password: password,
        salt: params.salt,
        expectedVerifier: params.verifier,
        iterations: params.iterations,
        hashLen: params.hashLen,
      );
      if (!ok) throw Exception('Password inválida');
      
      return LusKeyService.deriveEncKeyMemory(
        password: password,
        salt: params.salt,
        iterations: params.iterations,
        hashLen: params.hashLen,
      );
    });
    
    return encKey;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // BACKGROUND SERVICES
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _startBackgroundServices(List<int> encKey) async {
    if (_backgroundServicesStarted) return;

    sl.logger.debug('Starting background services...');

    // Cada paso se aísla en try/catch: el flujo es fire-and-forget desde
    // login, así que una excepción acá no debería tirar la app abajo. Antes,
    // un fallo en Workmanager().initialize() (frecuente en iOS si los BGTask
    // identifiers no están registrados en AppDelegate) propagaba al isolate
    // y se perdía silenciosamente.
    try {
      await sl.backgroundSync.initialize();
    } catch (e, st) {
      sl.logger.error('Workmanager initialize failed', ctx: {
        'event': 'workmanager_init_error',
        'error': e.toString(),
        'stack': st.toString(),
      });
      // No relanzamos: queremos seguir abriendo el resto de los servicios
      // y dejar que la app funcione (sin sync en background).
    }

    try {
      await sl.backgroundSync.schedulePeriodicSync();
    } catch (e) {
      sl.logger.warn('Failed to schedule periodic background sync', ctx: {
        'error': e.toString(),
      });
    }

    // Registrar handler de tap-to-retry. Si la app fue lanzada por tap en
    // notif con payload retry, dispara scheduleImmediateSync ahora mismo
    // (cold-start tap).
    try {
      await WorkerNotificationService.setRetryHandler(
        () => sl.backgroundSync.scheduleImmediateSync(),
      );
    } catch (e) {
      sl.logger.warn('Failed to register notification retry handler', ctx: {
        'error': e.toString(),
      });
    }

    // Registrar worker de upload (ya está envuelto en try/catch internamente)
    _registerUploadWorker(encKey);

    // Iniciar sync engine
    try {
      sl.syncEngine.start();
    } catch (e) {
      sl.logger.warn('Failed to start sync engine', ctx: {
        'error': e.toString(),
      });
    }

    // Nota: NotificationSync ya se inicializa en initForHome()
    // No duplicar aquí para evitar race conditions

    _backgroundServicesStarted = true;
    sl.logger.info('Background services started', ctx: {
      'event': 'background_services_started',
    });
  }

  /// Inicializa el servicio de sincronización de notificaciones.
  /// Inicializa el servicio de sincronización de notificaciones.
  Future<void> _initNotificationSync() async {
    var userId = sl.authRepository.currentUserId;
    
    // Fallback: si el cache está vacío, intentar refrescar
    if (userId == null || userId.isEmpty) {
      sl.logger.warn('NotificationSync: userId vacío, intentando refrescar auth');
      final isAuth = await sl.authRepository.isAuthenticated();
      if (isAuth) {
        userId = sl.authRepository.currentUserId;
      }
    }
    
    if (userId != null && userId.isNotEmpty) {
      await sl.notificationSync.initialize(userId);
      sl.logger.debug('NotificationSync initialized', ctx: {
        'userId': userId.substring(0, 8),
      });
    } else {
      sl.logger.warn('NotificationSync: no se pudo obtener userId, servicio no inicializado');
    }
  }

  void _registerUploadWorker(List<int> encKey) {
    try {
      final encKeyB64 = base64UrlEncode(encKey);
      
      Workmanager().registerOneOffTask(
        WorkmanagerIds.initialUpload,
        WorkmanagerIds.reportUploadTask,
        inputData: {
          'url': EnvironmentConfig.supabaseUrl,
          'anonKey': EnvironmentConfig.supabaseAnonKey,
          'encKey': encKeyB64,
        },
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.keep,
      );
      
      sl.logger.debug('Upload worker registered');
    } catch (e) {
      sl.logger.warn('Failed to register upload worker', ctx: {
        'error': e.toString(),
      });
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LAZY LOADING
  // ══════════════════════════════════════════════════════════════════════════

  /// Inicia la carga de catálogos en background (fire-and-forget).
  ///
  /// Llamar inmediatamente después del login exitoso para que
  /// los datos vayan cargando mientras la UI navega a Home.
  void startCatalogSyncInBackground() {
    if (_catalogSyncStarted) return;
    
    _catalogSyncStarted = true;
    sl.logger.debug('Starting catalog sync in background...');
    
    _catalogSyncFuture = _doCatalogSync();
    
    // Fire-and-forget: no esperamos el resultado aquí
    unawaited(_catalogSyncFuture);
  }
  
  Future<void> _doCatalogSync() async {
    final t0 = DateTime.now();

    try {
      // Esperar a que los repos diferidos estén inicializados.
      // startCatalogSyncInBackground() se dispara antes de initForHome(),
      // así que _catalogRepository puede no existir aún.
      for (var i = 0; i < 50 && !sl.isDeferredReady; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (!sl.isDeferredReady) {
        sl.logger.warn('Catalog sync skipped: deferred repos not ready', ctx: {
          'event': 'catalog_sync_skip_deferred_not_ready',
        });
        _catalogSyncStarted = false; // Permitir reintento
        return;
      }

      // Validar sesión SDK antes de hacer requests de red.
      // Sin esto, los requests van como rol anon → 401.
      final hasSession = await sl.authRepository.ensureValidSdkSession();
      if (!hasSession) {
        sl.logger.warn('Catalog sync skipped: no valid SDK session', ctx: {
          'event': 'catalog_sync_skip_no_session',
        });
        // No setear _catalogHomeReady y permitir reintento (D-25): sin esto
        // quedaba «ya arrancó» y la bajada no volvía hasta reabrir la app. El
        // ciclo del motor también la reintenta con cada disparo.
        _allowCatalogSyncRetry();
        return;
      }

      final result = await sl.catalogRepository.syncAll();
      if (result.isFailure) {
        // El resultado se mira (D-25): un fallo no marca «listo».
        sl.logger.warn('Catalog sync failed', ctx: {
          'event': 'catalog_sync_failed',
          'error': result.error.toString(),
        });
        _allowCatalogSyncRetry();
        return;
      }
      _catalogHomeReady = true;
      _catalogReportFormReady = true;

      final elapsed = DateTime.now().difference(t0).inMilliseconds;
      sl.logger.info('Catalog sync completed', ctx: {
        'event': 'catalog_sync_complete',
        'duration_ms': elapsed,
      });
    } catch (e) {
      sl.logger.error('Catalog sync failed', ctx: {
        'event': 'catalog_sync_error',
        'error': e.toString(),
      });
      _allowCatalogSyncRetry();
      // No relanzar: los catálogos locales siguen disponibles
    }
  }

  /// Deja que `startCatalogSyncInBackground` / `ensureCatalogsForHome` vuelvan a
  /// intentar la bajada (la que falló ya no cuenta como «arrancada»).
  void _allowCatalogSyncRetry() {
    _catalogSyncStarted = false;
    _catalogSyncFuture = null;
  }

  /// Precarga catálogos necesarios para Home (piscinas asignadas).
  ///
  /// Offline-first:
  /// 1. Si el caché Hive tiene cuentas + piscinas → marca ready y dispara
  ///    delta-sync en background (no bloquea la UI).
  /// 2. Si el caché está vacío (primer login post-install) → bloquea hasta
  ///    completar el sync inicial.
  Future<void> ensureCatalogsForHome() async {
    if (_catalogHomeReady) return;

    // 1. Camino offline-first: si Hive ya tiene catálogo, renderizamos local
    //    y dejamos que el delta-sync (versión vs servidor) corra en background.
    if (sl.isDeferredReady) {
      try {
        final hasLocal = await sl.catalogRepository.hasMinimalLocalData();
        if (hasLocal) {
          _catalogHomeReady = true;
          sl.logger.info('ensureCatalogsForHome: local cache hit', ctx: {
            'event': 'catalog_home_local_hit',
          });
          // Refresh en background (delta-sync). Fire-and-forget.
          startCatalogSyncInBackground();
          return;
        }
      } catch (e) {
        sl.logger.warn('ensureCatalogsForHome: hasMinimalLocalData failed', ctx: {
          'error': e.toString(),
        });
        // Caer al camino bloqueante.
      }
    }

    // 2. Caché vacío: si ya hay un sync en curso, esperarlo.
    if (_catalogSyncFuture != null) {
      await _catalogSyncFuture;
      return;
    }

    // 3. Sin caché y sin sync previo → bloquear hasta tener datos.
    final hasSession = await sl.authRepository.ensureValidSdkSession();
    if (!hasSession) {
      sl.logger.warn('ensureCatalogsForHome skipped: no valid SDK session');
      return;
    }

    final t0 = DateTime.now();
    sl.logger.debug('Loading catalogs for Home (sync mode)...');

    final result = await sl.catalogRepository.syncAll();
    if (result.isFailure) {
      // Sin catálogo y sin poder bajarlo: no se marca «listo», así el próximo
      // intento (volver a Home, el ciclo del motor) lo vuelve a pedir.
      sl.logger.warn('Home catalogs sync failed', ctx: {
        'event': 'catalog_home_sync_failed',
        'error': result.error.toString(),
      });
      return;
    }

    _catalogHomeReady = true;

    final elapsed = DateTime.now().difference(t0).inMilliseconds;
    sl.logger.debug('Home catalogs ready in ${elapsed}ms');
  }

  /// Precarga catálogos necesarios para ReportForm.
  Future<void> ensureCatalogsForReportForm() async {
    if (_catalogReportFormReady) return;
    
    final t0 = DateTime.now();
    sl.logger.debug('Loading catalogs for ReportForm...');

    // Asegurar que los de Home estén listos
    await ensureCatalogsForHome();

    // Productos, categorías, marcas, tareas
    // TODO: Implementar sync granular cuando se implemente CatalogRemoteDataSource

    _catalogReportFormReady = true;
    
    final elapsed = DateTime.now().difference(t0).inMilliseconds;
    sl.logger.debug('ReportForm catalogs ready in ${elapsed}ms');
  }

  // ══════════════════════════════════════════════════════════════════════════
  // WAITS
  // ══════════════════════════════════════════════════════════════════════════

  /// Espera a que Supabase esté listo.
  Future<void> waitForSupabase() async {
    while (!_supabaseLoaded) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Espera a que el service locator esté listo.
  Future<void> waitForServiceLocator() async {
    while (!_serviceLocatorLoaded) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Espera a que la inicialización crítica esté completa.
  Future<void> waitForCritical() async {
    while (!isCriticalReady) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // RESET
  // ══════════════════════════════════════════════════════════════════════════

  /// Reinicia todos los flags (para testing o logout completo).
  void reset() {
    _supabaseLoaded = false;
    _serviceLocatorLoaded = false;
    _lusProvisioned = false;
    _lusUnlocked = false;
    _backgroundServicesStarted = false;
    _catalogHomeReady = false;
    _catalogReportFormReady = false;
    _catalogSyncStarted = false;
    _catalogSyncFuture = null;
    _isInitializing = false;
    _initFuture = null;
  }
}

/// Alias para acceso rápido.
AppInitializationService get appInit => AppInitializationService();
