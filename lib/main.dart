import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import 'core/service_locator.dart';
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
      title: 'GPG - Gestor Piletería',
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

class _AppRootState extends State<_AppRoot> {
  /// null = mostrando splash, true = autenticado, false = no autenticado
  bool? _isAuthenticated;

  void _handleInitComplete(bool isAuthenticated) {
    if (mounted) {
      setState(() => _isAuthenticated = isAuthenticated);
    }
  }

  void _handleLoginSuccess() {
    setState(() => _isAuthenticated = true);
  }

  void _handleSignOut() {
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
