import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import 'core/service_locator.dart';
import 'presentation/features/features.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Configurar entorno (cambiar para staging/production)
  EnvironmentConfig.setEnvironment(GustaguaEnvironment.local);

  // Configurar Supabase según entorno
  SupabaseClientConfig.configure(
    url: EnvironmentConfig.supabaseUrl,
    anonKey: EnvironmentConfig.supabaseAnonKey,
  );
  await SupabaseClientConfig.initialize();

  // Inicializar servicios locales (Hive, etc)
  await sl.init();

  runApp(const GpgApp());
}

class GpgApp extends StatelessWidget {
  const GpgApp({super.key});

  @override
  Widget build(BuildContext context) {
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
      child: MaterialApp(
        title: 'GPG - Gestor Piletería',
        debugShowCheckedModeBanner: false,
        theme: GustaguaTheme.light,
        darkTheme: GustaguaTheme.dark,
        themeMode: ThemeMode.system,
        home: const _AppRoot(),
      ),
    );
  }
}

/// Root widget que maneja la navegación auth/home.
class _AppRoot extends StatefulWidget {
  const _AppRoot();

  @override
  State<_AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<_AppRoot> {
  bool _isLoading = true;
  bool _isAuthenticated = false;

  @override
  void initState() {
    super.initState();
    _checkAuth();
  }

  Future<void> _checkAuth() async {
    final isAuth = await sl.authRepository.isAuthenticated();
    if (mounted) {
      setState(() {
        _isAuthenticated = isAuth;
        _isLoading = false;
      });
    }
  }

  void _handleLoginSuccess() {
    setState(() {
      _isAuthenticated = true;
    });
  }

  void _handleSignOut() {
    setState(() {
      _isAuthenticated = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (_isAuthenticated) {
      return HomeView(onSignOut: _handleSignOut);
    }

    return LoginView(onLoginSuccess: _handleLoginSuccess);
  }
}
