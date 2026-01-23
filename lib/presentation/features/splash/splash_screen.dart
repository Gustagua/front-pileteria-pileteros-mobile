import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../../infra/bootstrap/app_initialization_service.dart';
import '../../../infra/notifications/notification_service.dart';

/// Pantalla de splash que se muestra mientras se inicializa la app.
///
/// Ejecuta la inicialización en background mientras muestra
/// el logo y un indicador de progreso al usuario.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    required this.onInitComplete,
  });

  /// Callback cuando la inicialización termina.
  /// Recibe true si el usuario está autenticado.
  final void Function(bool isAuthenticated) onInitComplete;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  String _status = 'Iniciando...';
  bool _hasError = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _runInitialization();
  }

  Future<void> _runInitialization() async {
    try {
      // Paso 1: Inicialización mínima (Hive crítico + Supabase)
      _updateStatus('Cargando configuración...');
      await appInit.initMinimalForLogin();

      // Paso 2: Verificar autenticación
      _updateStatus('Verificando sesión...');
      final isAuth = await appInit.checkAuthStatus();

      // Paso 3: Si está autenticado, inicializar boxes diferidos
      if (isAuth) {
        _updateStatus('Preparando datos...');
        await appInit.initForHome();
      }

      // Paso 4: Solicitar permisos de notificación (no bloquea)
      _requestNotificationPermissions();

      // Completar
      if (mounted) {
        widget.onInitComplete(isAuth);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _hasError = true;
          _errorMessage = e.toString();
        });
      }
    }
  }

  void _updateStatus(String status) {
    if (mounted) {
      setState(() => _status = status);
    }
  }

  /// Solicita permisos de notificación (fire-and-forget).
  void _requestNotificationPermissions() {
    NotificationService.instance.hasPermission().then((hasPermission) {
      if (!hasPermission) {
        NotificationService.instance.requestPermissions();
      }
    });
  }

  Future<void> _retry() async {
    setState(() {
      _hasError = false;
      _errorMessage = null;
    });
    await _runInitialization();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: GustaguaColors.primaryCyan,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Logo
              const Icon(
                Icons.water_drop,
                size: 80,
                color: Colors.white,
              ),
              const SizedBox(height: GustaguaSpacing.lg),
              
              // Nombre de la app
              Text(
                'GPG',
                style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'Gestor Piletería Gustagua',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Colors.white.withValues(alpha: 0.8),
                ),
              ),
              
              const SizedBox(height: GustaguaSpacing.xxl),
              
              // Estado o error
              if (_hasError) ...[
                Icon(
                  Icons.error_outline,
                  size: 48,
                  color: Colors.white.withValues(alpha: 0.9),
                ),
                const SizedBox(height: GustaguaSpacing.md),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: GustaguaSpacing.xl),
                  child: Text(
                    'Error al iniciar la aplicación',
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Colors.white,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: GustaguaSpacing.sm),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: GustaguaSpacing.xl),
                  child: Text(
                    _errorMessage ?? 'Error desconocido',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: GustaguaSpacing.lg),
                ElevatedButton.icon(
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Reintentar'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: GustaguaColors.primaryCyan,
                  ),
                ),
              ] else ...[
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
                const SizedBox(height: GustaguaSpacing.md),
                Text(
                  _status,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
