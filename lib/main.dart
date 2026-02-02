import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import 'core/service_locator.dart';
import 'domain/repositories/queue_repository.dart';
import 'infra/notifications/push_notification_service.dart';
import 'infra/notifications/worker_notification_service.dart';
import 'presentation/features/features.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Configurar entorno (cambiar para staging/production)
  EnvironmentConfig.setEnvironment(GustaguaEnvironment.local);

  // Ejecutar app inmediatamente - la inicialización pesada se hace en SplashScreen
  runApp(const GpgApp());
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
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
    // Cuando la app vuelve (solo cancelar si no hay pendientes)
    else if (state == AppLifecycleState.resumed) {
      _onAppResumed();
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
    } catch (_) {
      // Ignorar errores silenciosamente
    }
  }

  /// Cuando la app vuelve, pausar notificación de sync si no hay pendientes.
  Future<void> _onAppResumed() async {
    try {
      final sl = ServiceLocator.instance;
      
      // Refrescar notificaciones in-app
      sl.notificationSync.resume();
    } catch (_) {}
  }

  void _handleInitComplete(bool isAuthenticated) {
    if (mounted) {
      setState(() => _isAuthenticated = isAuthenticated);
    }
  }

  void _handleLoginSuccess() {
    setState(() => _isAuthenticated = true);
    // Sincronizar token FCM con servidor después del login
    PushNotificationService.instance.syncTokenWithServer();
  }

  void _handleSignOut() {
    // Limpiar token FCM del servidor al cerrar sesión
    PushNotificationService.instance.clearServerToken();
    setState(() => _isAuthenticated = false);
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
class _AuthenticatedApp extends StatelessWidget {
  const _AuthenticatedApp({
    required this.isAuthenticated,
    required this.onLoginSuccess,
    required this.onSignOut,
  });

  final bool isAuthenticated;
  final VoidCallback onLoginSuccess;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final sl = ServiceLocator.instance;

    // Si no está autenticado, solo mostrar LoginView sin providers diferidos
    // (los repos diferidos no están inicializados aún)
    if (!isAuthenticated) {
      return LoginView(onLoginSuccess: onLoginSuccess);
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
      ],
      child: HomeView(onSignOut: onSignOut),
    );
  }
}
