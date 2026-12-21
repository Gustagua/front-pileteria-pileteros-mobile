import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import 'core/service_locator.dart';
import 'domain/repositories/auth_repository.dart';
import 'domain/repositories/queue_repository.dart';
import 'infra/crash_reporting/crash_reporting_config.dart';
import 'infra/crash_reporting/sentry_crash_reporter.dart';
import 'infra/notifications/active_visits_tracker.dart';
import 'infra/notifications/notification_permission_adapters.dart';
import 'infra/notifications/notification_permission_prompt.dart';
import 'infra/notifications/push_notification_service.dart';
import 'infra/notifications/worker_notification_service.dart';
import 'infra/sync/runtime/sync_runtime.dart';
import 'presentation/features/features.dart';
import 'presentation/features/notifications/viewmodels/supervisor_visits_viewmodel.dart';
import 'presentation/widgets/notification_permission_dialog.dart';
import 'presentation/widgets/persistent_sync_banner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Entorno resuelto centralmente desde core (dart-define/build mode).
  try {
    EnvironmentConfig.initializeFromBuild();

    // Validar que la configuración sea válida antes de continuar
    final url = EnvironmentConfig.supabaseUrl;
    final key = EnvironmentConfig.supabaseAnonKey;

    // ignore: avoid_print
    print('[MAIN] Environment: ${EnvironmentConfig.current}');
    // ignore: avoid_print
    print('[MAIN] Supabase URL: $url');
    // ignore: avoid_print
    print('[MAIN] Supabase key length: ${key.length}');

    if (url.isEmpty || key.isEmpty) {
      // ignore: avoid_print
      print('[MAIN] ❌ FATAL: Invalid Supabase configuration');
      runApp(const _ErrorApp(
        message: 'Error de configuración: credenciales de Supabase inválidas.\n\n'
            'Por favor, reinstala la aplicación desde TestFlight.',
      ));
      return;
    }
  } catch (e, st) {
    // ignore: avoid_print
    print('[MAIN] ❌ FATAL: Environment initialization failed: $e\n$st');
    runApp(_ErrorApp(
      message: 'Error de inicialización: $e\n\n'
          'Por favor, contacta a soporte.',
    ));
    return;
  }

  // Reporte de errores (G-19): si hay SENTRY_DSN, el SDK engancha los errores
  // de Flutter y las caídas nativas y arranca la app; si no, la app corre igual
  // sin reportar. Ejecutar app inmediatamente - la inicialización pesada se
  // hace en SplashScreen.
  await SentryCrashReporter.start(
    CrashReportingConfig.fromBuild(
      environment: EnvironmentConfig.current.name,
    ),
    appRunner: (reporter) {
      ServiceLocator.instance.crashReporter = reporter;
      runApp(const GpgApp());
    },
  );
}

class GpgApp extends StatelessWidget {
  const GpgApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GPGustagua',
      debugShowCheckedModeBanner: false,
      theme: GustaguaTheme.light,
      darkTheme: GustaguaTheme.dark,
      themeMode: ThemeMode.system,
      home: const _AppRoot(),
    );
  }
}

/// Root widget que maneja el splash, auth y home.
class _AppRoot extends StatefulWidget {
  const _AppRoot();

  @override
  State<_AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<_AppRoot> with WidgetsBindingObserver {
  /// null = mostrando splash, true = autenticado, false = no autenticado
  bool? _isAuthenticated;

  /// Suscripción a cambios de auth para detectar sesión inválida.
  StreamSubscription<AuthUser?>? _authStateSub;

  /// Suscripción a la máquina de estados (synced/unsynced/signedOut).
  /// Detecta signedOut para forzar logout; el banner unsynced lo maneja
  /// el widget [PersistentSyncBanner] suscripto independientemente.
  StreamSubscription? _syncStateSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _authStateSub?.cancel();
    _syncStateSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isAuthenticated != true) return;

    // Cuando la app va a background o se pausa
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _showPendingReportsNotification();
    }
    if (state == AppLifecycleState.paused) {
      // Lo que esperaba para agruparse sale ya: después de irse, la app puede
      // no volver a tener turno.
      _notifySyncRuntime((runtime) => unawaited(runtime.appPaused()));
    } else if (state == AppLifecycleState.resumed) {
      // Cuando la app vuelve (solo cancelar si no hay pendientes)
      _onAppResumed();
    }
  }

  /// Avisa al motor nuevo (mobile#65). Sin motor (todavía no arrancó o no pudo
  /// arrancar) no hace nada, y un fallo nunca rompe el ciclo de vida de la app.
  void _notifySyncRuntime(void Function(SyncRuntime runtime) notify) {
    try {
      final runtime = ServiceLocator.instance.syncRuntime;
      if (runtime != null) notify(runtime);
    } catch (e) {
      ServiceLocator.instance.logIgnored('sync_runtime_notify', e);
    }
  }

  /// Muestra notificación de reportes pendientes al salir de la app.
  Future<void> _showPendingReportsNotification() async {
    try {
      final sl = ServiceLocator.instance;
      final stats = await sl.queueRepository.getQueueStats();

      stats.when(
        success: (data) {
          final pending = data[QueueItemStatus.pending] ?? 0;
          final failed = data[QueueItemStatus.failed] ?? 0;
          final total = pending + failed;

          if (total > 0) {
            // Usar servicio unificado para evitar notificaciones duplicadas
            WorkerNotificationService.showProgress(
              state: QueueNotificationState.waitingConnection,
              pendingCount: pending,
              failedCount: failed,
              total: total,
            );
          } else {
            // No hay pendientes - cancelar cualquier notificación previa
            WorkerNotificationService.cancelProgress();
          }
        },
        failure: (_) {},
      );
    } catch (e) {
      // La notificación de pendientes es accesoria: no rompe el paso a segundo plano.
      ServiceLocator.instance.logIgnored('pending_reports_notification', e);
    }
  }

  /// Cuando la app vuelve, pausar notificación de sync si no hay pendientes.
  Future<void> _onAppResumed() async {
    // El motor nuevo (mobile#65). Va primero y aparte, como el pedido viejo.
    _notifySyncRuntime((runtime) => runtime.appResumed());

    // Si hay algo pendiente y la sesión vive, pedir la subida ahora (D-02).
    // Va primero y aparte: que falle el refresco de notificaciones no debe
    // dejar lo pendiente sin pedir.
    try {
      unawaited(
        ServiceLocator.instance.syncTrigger.requestIfPending('app_resumed'),
      );
    } catch (e) {
      ServiceLocator.instance.logIgnored('resume_sync_request', e);
    }

    try {
      final sl = ServiceLocator.instance;
      
      // Refrescar notificaciones in-app
      unawaited(sl.notificationSync.resume());
    } catch (e) {
      ServiceLocator.instance.logIgnored('resume_notifications', e);
    }
  }

  /// Apertura en frío con sesión: pide la subida de lo que quedó pendiente.
  /// Antes solo se registraba la tarea de fondo al ingresar con contraseña.
  void _requestUploadOnColdStart() {
    try {
      unawaited(
        ServiceLocator.instance.syncTrigger.requestIfPending('cold_start'),
      );
    } catch (_) {
      // El locator todavía no armó los servicios de sync: la próxima apertura
      // o el próximo regreso a primer plano lo piden.
    }
  }

  /// Asocia los reportes de errores al ID de la cuenta (nunca correo ni nombre).
  void _identifyForCrashReports() {
    try {
      final sl = ServiceLocator.instance;
      final userId = sl.authRepository.currentUserId;
      if (userId != null) sl.crashReporter.identifyUser(userId);
    } catch (_) {
      // Sin locator o sin sesión todavía: se asocia en el próximo ingreso.
    }
  }

  void _handleInitComplete(bool isAuthenticated) {
    if (mounted) {
      setState(() => _isAuthenticated = isAuthenticated);
      if (isAuthenticated) {
        _identifyForCrashReports();
        _startAuthStateListener();
        _requestUploadOnColdStart();
        _notifySyncRuntime((runtime) => runtime.appStarted());
        _askNotificationPermissionOnce();
      }
    }
  }

  /// Permiso de notificaciones: una sola vez, después del login, con una
  /// explicación antes del diálogo del sistema. Sin él la app funciona igual.
  void _askNotificationPermissionOnce() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        NotificationPermissionPrompt(
          gateway: const PermissionHandlerNotificationGateway(),
          memory: const SharedPrefsNotificationPermissionMemory(),
        ).ensureAsked(
          explain: () async =>
              mounted && await showNotificationPermissionExplanation(context),
        ),
      );
    });
  }

  void _handleLoginSuccess() {
    setState(() => _isAuthenticated = true);
    _identifyForCrashReports();
    _startAuthStateListener();
    // El piletero acaba de iniciar sesión: lo pendiente de su usuario sale ya.
    _notifySyncRuntime((runtime) => runtime.sessionStarted());
    // Sincronizar token FCM con servidor después del login
    PushNotificationService.instance.syncTokenWithServer();
    _askNotificationPermissionOnce();
  }

  void _handleSignOut() {
    ServiceLocator.instance.crashReporter.clearUser();
    _authStateSub?.cancel();
    _authStateSub = null;
    _syncStateSub?.cancel();
    _syncStateSub = null;
    // El token FCM se da de baja ANTES de cerrar la sesión (RequestSignOutUseCase):
    // acá ya no hay sesión y el servidor no sabría de quién es.
    // Limpiar el stack de navegación para volver a la raíz
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    setState(() => _isAuthenticated = false);
  }

  /// Escucha la máquina de estados de auth.
  ///
  /// - [AuthState.signedOut]: forzar redirect a login (sesión revocada o
  ///   logout explícito).
  /// - [AuthState.unsynced]: NO forzar logout. La app sigue funcionando
  ///   offline; el banner [PersistentSyncBanner] avisa al usuario.
  /// - [AuthState.synced]: nada que hacer.
  void _startAuthStateListener() {
    _authStateSub?.cancel();
    _syncStateSub?.cancel();
    try {
      final authRepo = ServiceLocator.instance.authRepository;

      _syncStateSub = authRepo.watchSyncState().listen((state) {
        if (state == AuthState.signedOut && _isAuthenticated == true) {
          debugPrint('[AppRoot] Sesión revocada, forzando re-login');
          _handleSignOut();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(
                  content: Text(
                    'Tu sesión fue revocada. Por favor iniciá sesión nuevamente.',
                  ),
                  duration: Duration(seconds: 5),
                ),
              );
            }
          });
        }
        // unsynced y synced: no hace nada acá; el banner se renderiza
        // independientemente vía PersistentSyncBanner suscripto al stream.
      });

      // Backwards-compat: si algún consumidor antiguo emite null vía
      // watchAuthState (signOut explícito), también lo manejamos.
      _authStateSub = authRepo.watchAuthState().listen((user) {
        if (user == null && _isAuthenticated == true) {
          debugPrint('[AppRoot] watchAuthState emitió null (legacy)');
          _handleSignOut();
        }
      });
    } catch (e) {
      debugPrint('[AppRoot] Error iniciando auth state listener: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Mostrar splash mientras se inicializa
    if (_isAuthenticated == null) {
      return SplashScreen(onInitComplete: _handleInitComplete);
    }

    // Una vez inicializado, proveer servicios y mostrar login/home
    return _AuthenticatedApp(
      isAuthenticated: _isAuthenticated!,
      onLoginSuccess: _handleLoginSuccess,
      onSignOut: _handleSignOut,
    );
  }
}

/// Widget que provee servicios una vez que están inicializados.
class _AuthenticatedApp extends StatefulWidget {
  const _AuthenticatedApp({
    required this.isAuthenticated,
    required this.onLoginSuccess,
    required this.onSignOut,
  });

  final bool isAuthenticated;
  final VoidCallback onLoginSuccess;
  final VoidCallback onSignOut;

  @override
  State<_AuthenticatedApp> createState() => _AuthenticatedAppState();
}

class _AuthenticatedAppState extends State<_AuthenticatedApp> {
  SupervisorVisitsViewModel? _supervisorVisitsViewModel;
  bool _supervisorInitDone = false;

  @override
  void didUpdateWidget(covariant _AuthenticatedApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Cuando cambia de no-autenticado a autenticado, inicializar tracker
    if (widget.isAuthenticated && !oldWidget.isAuthenticated) {
      _initSupervisorTracker();
    }
    // Cuando cambia de autenticado a no-autenticado (sign out), limpiar
    if (!widget.isAuthenticated && oldWidget.isAuthenticated) {
      _disposeSupervisorTracker();
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.isAuthenticated) {
      _initSupervisorTracker();
    }
  }

  Future<void> _initSupervisorTracker() async {
    if (_supervisorInitDone) return;
    _supervisorInitDone = true;

    final sl = ServiceLocator.instance;
    final userResult = await sl.authRepository.getCurrentUser();
    final user = userResult.when(success: (u) => u, failure: (_) => null);

    if (user == null || !user.isSupervisor) return;

    final tracker = ActiveVisitsTracker(
      supervisorId: user.id,
      cuentaIds: user.cuentasAsignadas,
    );
    await tracker.start();

    if (!mounted) {
      tracker.dispose();
      return;
    }

    setState(() {
      _supervisorVisitsViewModel =
          SupervisorVisitsViewModel(tracker: tracker);
    });
  }

  void _disposeSupervisorTracker() {
    _supervisorVisitsViewModel?.dispose();
    _supervisorVisitsViewModel = null;
    _supervisorInitDone = false;
  }

  @override
  void dispose() {
    _disposeSupervisorTracker();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sl = ServiceLocator.instance;

    // Si no está autenticado, solo mostrar LoginView sin providers diferidos
    // (los repos diferidos no están inicializados aún)
    if (!widget.isAuthenticated) {
      return LoginView(onLoginSuccess: widget.onLoginSuccess);
    }

    // Una vez autenticado, los repos diferidos ya están inicializados
    return MultiProvider(
      providers: [
        // Proveer repositorios
        Provider.value(value: sl.authRepository),
        Provider.value(value: sl.catalogRepository),
        Provider.value(value: sl.reportRepository),
        Provider.value(value: sl.queueRepository),
        // Proveer servicios
        Provider.value(value: sl.syncEngine),
        Provider.value(value: sl.connectivity),
        Provider.value(value: sl.logger),
        // Supervisor visits (null si no es supervisor o aún no inicializado)
        ChangeNotifierProvider<SupervisorVisitsViewModel?>.value(
          value: _supervisorVisitsViewModel,
        ),
      ],
      // Stack: banner arriba (visible solo si AuthState.unsynced) + HomeView.
      child: Column(
        children: [
          PersistentSyncBanner(authRepository: sl.authRepository),
          Expanded(child: HomeView(onSignOut: widget.onSignOut)),
        ],
      ),
    );
  }
}

/// App de error para mostrar cuando falla la inicialización crítica.
class _ErrorApp extends StatelessWidget {
  const _ErrorApp({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GPGustagua - Error',
      debugShowCheckedModeBanner: false,
      theme: GustaguaTheme.light,
      home: Scaffold(
        backgroundColor: GustaguaColors.error,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(GustaguaSpacing.xl),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.error_outline,
                  size: 80,
                  color: Colors.white,
                ),
                const SizedBox(height: GustaguaSpacing.xl),
                const Text(
                  'Error de Inicialización',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: GustaguaSpacing.lg),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 16,
                    color: Colors.white,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
