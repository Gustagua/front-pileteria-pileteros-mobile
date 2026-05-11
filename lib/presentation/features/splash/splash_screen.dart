import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../../infra/bootstrap/app_initialization_service.dart';
import '../../../infra/notifications/notification_service.dart';

/// Pantalla de splash que se muestra mientras se inicializa la app.
///
/// Diseño minimalista:
/// - Logo centrado (marca Gustagua)
/// - Barra de progreso lineal en la parte inferior
/// - Fondo adaptativo según el tema (light/dark)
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
  bool _hasError = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _runInitialization();
  }

  Future<void> _runInitialization() async {
    try {
      // ignore: avoid_print
      print('[SplashScreen] Starting initialization...');

      // Paso 1: Inicialización mínima (Hive crítico + Supabase)
      // ignore: avoid_print
      print('[SplashScreen] Step 1: initMinimalForLogin');
      await appInit.initMinimalForLogin();
      // ignore: avoid_print
      print('[SplashScreen] Step 1: ✅ Complete');

      // Paso 2: Verificar autenticación
      // ignore: avoid_print
      print('[SplashScreen] Step 2: checkAuthStatus');
      final isAuth = await appInit.checkAuthStatus();
      // ignore: avoid_print
      print('[SplashScreen] Step 2: ✅ isAuth=$isAuth');

      // Paso 3: Si está autenticado, inicializar boxes diferidos
      if (isAuth) {
        // ignore: avoid_print
        print('[SplashScreen] Step 3: initForHome');
        await appInit.initForHome();
        // ignore: avoid_print
        print('[SplashScreen] Step 3: ✅ Complete');
      }

      // Paso 4: Solicitar permisos de notificación (no bloquea)
      _requestNotificationPermissions();

      // Completar
      // ignore: avoid_print
      print('[SplashScreen] Initialization complete, transitioning to ${isAuth ? 'Home' : 'Login'}');

      if (mounted) {
        widget.onInitComplete(isAuth);
      }
    } catch (e, st) {
      // ignore: avoid_print
      print('[SplashScreen] ❌ Initialization FAILED: $e\n$st');

      if (mounted) {
        setState(() {
          _hasError = true;
          _errorMessage = e.toString();
        });
      }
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
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            // Espacio superior flexible
            const Spacer(flex: 2),
            
            // Logo centrado
            const GustaguaLogo.mark(size: 120),
            
            // Espacio inferior flexible
            const Spacer(flex: 3),
            
            // Estado de error o barra de carga
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: GustaguaSpacing.xl,
                vertical: GustaguaSpacing.lg,
              ),
              child: _hasError 
                  ? _buildErrorContent(theme) 
                  : _buildLoadingBar(theme),
            ),
            
            const SizedBox(height: GustaguaSpacing.md),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingBar(ThemeData theme) {
    return LinearProgressIndicator(
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
      valueColor: AlwaysStoppedAnimation<Color>(theme.colorScheme.primary),
    );
  }

  Widget _buildErrorContent(ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.error_outline,
          size: 48,
          color: theme.colorScheme.error,
        ),
        const SizedBox(height: GustaguaSpacing.md),
        Text(
          'Error al iniciar la aplicación',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurface,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.sm),
        Text(
          _errorMessage ?? 'Error desconocido',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
          textAlign: TextAlign.center,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: GustaguaSpacing.lg),
        AdaptiveButton(
          text: 'Reintentar',
          icon: Icons.refresh,
          onPressed: _retry,
        ),
      ],
    );
  }
}
