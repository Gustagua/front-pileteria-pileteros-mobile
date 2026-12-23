import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../application/usecases/auth/resolve_login_use_case.dart';
import '../../../../core/service_locator.dart';
import '../../../../domain/core/result.dart';
import '../../../../infra/bootstrap/app_initialization_service.dart';
import '../../../../infra/auth/lus_key_service.dart';

/// HU-M-02.
const _wrongPasswordMessage =
    'Contraseña incorrecta.\nUsa la misma contraseña que configuraste en tu primer acceso.';

/// Pantalla de login para pileteros con flujo LUS/RAS.
///
/// Flujo:
/// - **Contra el servidor** (sin LUS provisionado, o la contraseña no coincide y
///   hay conexión): requiere conexión.
///   1. Login remoto Supabase Auth
///   2. Provisionar LUS con la misma contraseña
///   3. Navegar a Home
///
/// - **Logins posteriores (LUS provisionado)**:
///   1. Verificar contraseña localmente (LUS) - funciona offline
///   2. Si hay conexión, refresh silencioso de sesión Supabase en background
///   3. Navegar a Home inmediatamente
class LoginView extends StatefulWidget {
  const LoginView({super.key, this.onLoginSuccess});

  /// Callback cuando el login es exitoso.
  final VoidCallback? onLoginSuccess;

  @override
  State<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<LoginView> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _errorMessage;
  bool _lusProvisioned = false;

  @override
  void initState() {
    super.initState();
    _loadInitialState();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialState() async {
    // Cargar último email usado
    final prefs = await SharedPreferences.getInstance();
    final lastEmail = prefs.getString('last_email');
    if (lastEmail != null && mounted) {
      _emailController.text = lastEmail;
    }

    // Verificar si LUS está provisionado
    final lusProvisioned = await LusKeyService().isProvisioned();
    if (mounted) {
      setState(() {
        _lusProvisioned = lusProvisioned;
      });
    }
  }

  Future<void> _saveEmail(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_email', email);
  }

  Future<void> _handleLogin() async {
    // El teclado puede volver a enviar mientras hay un ingreso en curso.
    if (_isLoading || !_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final email = _emailController.text.trim();
    final password = _passwordController.text;

    try {
      final route = await ResolveLoginUseCase(
        isProvisioned: _lusProvisioned,
        verify: LusKeyService().verify,
        isOffline: _isOffline,
      )(password);

      switch (route) {
        case LoginRoute.online:
          // ========== Contra el servidor (requiere conexión) ==========
          await _handleOnlineLogin(
            email,
            password,
            // Con datos guardados se llega acá porque no coincidieron.
            isMismatch: _lusProvisioned,
          );
        case LoginRoute.local:
          // ========== Con los datos del teléfono (offline-first) ==========
          await _handleLocalLogin(email, password);
        case LoginRoute.wrongPassword:
          _showError(_wrongPasswordMessage);
      }
    } on AuthException catch (e) {
      _showError(_parseAuthError(e));
    } catch (e) {
      // Parsear cualquier otro error inesperado
      _showError(_parseGenericError(e));
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<bool> _isOffline() async {
    final connectivity = await Connectivity().checkConnectivity();
    return connectivity.contains(ConnectivityResult.none);
  }

  /// Ingreso contra Supabase: requiere conexión. [isMismatch]: la contraseña no
  /// coincidió con los datos de desbloqueo.
  Future<void> _handleOnlineLogin(
    String email,
    String password, {
    required bool isMismatch,
  }) async {
    // En debug/local, saltamos check de conectividad porque puede dar falsos negativos
    // En producción el check es útil para UX
    final skipConnectivityCheck = EnvironmentConfig.isDebug;
    
    if (!skipConnectivityCheck) {
      if (await _isOffline()) {
        _showError(
          'Primera vez requiere conexión a internet. '
          'Conéctate y vuelve a intentar.',
        );
        return;
      }
    }

    // Usar AuthRepository para login completo (guarda sesión + perfil)
    final result = await sl.authRepository.signInWithEmail(
      email: email,
      password: password,
    );

    if (result.isFailure) {
      // Sin respuesta del servidor, lo guardado es lo único que hay para decir.
      _showError(
        isMismatch && result.error is NetworkFailure
            ? _wrongPasswordMessage
            : result.error.message,
      );
      return;
    }

    // Guardar email para próximos logins
    await _saveEmail(email);

    // Provisionar LUS con la misma contraseña, a nombre de quien entró
    await appInit.provisionLUS(
      password,
      userId: result.value.id,
      email: email,
    );

    // Desbloquear LUS en background
    appInit.startUnlockLUSBackground(password, skipVerify: true);

    if (mounted) {
      setState(() {
        _lusProvisioned = true;
      });
    }

    // Iniciar carga de catálogos en background (no bloquea)
    appInit.startCatalogSyncInBackground();

    // Navegar a Home (inicializa boxes diferidos)
    await _goHome();
  }

  /// La contraseña ya coincidió con el LUS (offline-first).
  Future<void> _handleLocalLogin(String email, String password) async {
    // Sin sesión, el trabajo queda a nombre de quien activó el desbloqueo
    // (mobile#146). Si no se sabe quién es, decide el servidor.
    if (!await sl.authRepository.adoptOfflineOwner(email)) {
      await _handleOnlineLogin(email, password, isMismatch: false);
      return;
    }

    // Guardar email
    await _saveEmail(email);

    // Desbloquear LUS en background (arranca servicios)
    appInit.startUnlockLUSBackground(password, skipVerify: true);

    // Intentar restaurar sesión Supabase antes del sync (fire-and-forget)
    // El gate ensureValidSdkSession() en _doCatalogSync es el safety net real
    unawaited(_ensureRemoteSessionInBackground(email, password));

    // Iniciar carga de catálogos en background (no bloquea)
    appInit.startCatalogSyncInBackground();

    // Navegar a Home (inicializa boxes diferidos)
    await _goHome();
  }

  /// Intenta renovar o crear la sesión de Supabase en background: primero la
  /// renovación silenciosa y, si no alcanza, el ingreso completo con la
  /// contraseña ya validada. Si nada sale, queda `unsynced` y el aviso de Home
  /// lo dice; la navegación no se bloquea.
  Future<void> _ensureRemoteSessionInBackground(
    String email,
    String password,
  ) async {
    try {
      final connectivity = await Connectivity().checkConnectivity();
      if (connectivity.contains(ConnectivityResult.none)) return;

      // 1. Refresh silencioso (worker token primero, luego SDK).
      final ok = await sl.authRepository.refreshSilently();
      if (ok) {
        debugPrint('[LoginView] Sesión refrescada silenciosamente');
        return;
      }

      // 2. Refresh falló, hacer signIn completo (también re-emite worker token).
      debugPrint(
        '[LoginView] refreshSilently devolvió false, intentando signIn',
      );
      await sl.authRepository.signInWithEmail(
        email: email,
        password: password,
      );
    } on AuthException catch (e) {
      // 401/403: credenciales rechazadas en background. No bloquea el login
      // local; el AuthState quedará en signedOut o unsynced según corresponda.
      debugPrint('[LoginView] Auth error en background session: '
          '${e.message} (code: ${e.statusCode})');
    } catch (e) {
      debugPrint('[LoginView] Error en background session: $e');
    }
  }

  /// Inicializa boxes diferidos y navega a Home.
  ///
  /// Si initForHome falla NO navegamos: hacerlo dejaría a HomeView accediendo
  /// a servicios `late final` sin inicializar (LateInitializationError → crash
  /// nativo en iOS release). Mejor mostrar el error y dejar al usuario
  /// reintentar.
  Future<void> _goHome() async {
    if (!mounted) return;

    setState(() {
      _errorMessage = null;
    });

    try {
      await appInit.initForHome();
    } catch (e, st) {
      sl.logger.error('initForHome falló - abortando navegación a Home', ctx: {
        'event': 'init_for_home_failed',
        'error': e.toString(),
        'stack': st.toString(),
      });
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage =
            'No se pudieron preparar los datos. Verificá tu conexión '
            'e intentá iniciar sesión de nuevo.';
      });
      return;
    }

    if (!mounted) return;
    widget.onLoginSuccess?.call();
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _errorMessage = message;
    });
  }

  String _parseAuthError(AuthException e) {
    final msg = e.message.toLowerCase();

    // Credenciales inválidas
    if (msg.contains('invalid login') || msg.contains('invalid credentials')) {
      return 'Email o contraseña incorrectos. Verifica tus datos.';
    }

    // Email no confirmado
    if (msg.contains('email not confirmed')) {
      return 'Email no confirmado. Revisa tu bandeja de entrada.';
    }

    // Usuario no encontrado
    if (msg.contains('user not found')) {
      return 'No existe una cuenta con este email.';
    }

    // Demasiados intentos
    if (msg.contains('too many requests') || msg.contains('rate limit')) {
      return 'Demasiados intentos. Espera unos minutos e intenta de nuevo.';
    }

    // Sesión expirada
    if (msg.contains('session expired') || msg.contains('refresh token')) {
      return 'Sesión expirada. Ingresa tus credenciales nuevamente.';
    }

    // Error genérico de auth
    return 'Error de autenticación. Intenta nuevamente.';
  }

  String _parseGenericError(Object e) {
    final msg = e.toString().toLowerCase();

    // Sin conexión a internet
    if (msg.contains('socketexception') ||
        msg.contains('failed host lookup') ||
        msg.contains('network is unreachable') ||
        msg.contains('connection refused')) {
      return 'Sin conexión a internet.\nEl primer acceso requiere conexión para activar el modo offline.';
    }

    // Timeout
    if (msg.contains('timeout') || msg.contains('timed out')) {
      return 'La conexión tardó demasiado. Verifica tu internet e intenta de nuevo.';
    }

    // Error de servidor
    if (msg.contains('500') ||
        msg.contains('502') ||
        msg.contains('503') ||
        msg.contains('internal server')) {
      return 'El servidor no está disponible. Intenta más tarde.';
    }

    // Error de certificado SSL
    if (msg.contains('certificate') || msg.contains('handshake')) {
      return 'Error de seguridad en la conexión. Verifica tu red.';
    }

    // PostgrestException (error de base de datos)
    if (msg.contains('postgrest') || msg.contains('pgrst')) {
      return 'Error del servidor. Si persiste, contacta soporte.';
    }

    // Error desconocido - no mostrar detalles técnicos al usuario
    sl.logger.error('Login error no manejado', ctx: {'error': e.toString()});
    return 'Ocurrió un error inesperado. Intenta nuevamente.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mq = MediaQuery.of(context);
    final keyboardOpen = mq.viewInsets.bottom > 0;

    // Logo responsivo al teclado
    final logoHeight = (keyboardOpen
            ? mq.size.height * 0.12
            : mq.size.height * 0.18)
        .clamp(80.0, 200.0);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(GustaguaSpacing.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Logo
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      height: logoHeight,
                      child: const GustaguaLogo.full(),
                    ),

                    SizedBox(
                        height: keyboardOpen
                            ? GustaguaSpacing.md
                            : GustaguaSpacing.xxl),

                    // Título
                    Text(
                      'Iniciar Sesión',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),

                    const SizedBox(height: GustaguaSpacing.xs),

                    // Subtítulo con indicador de modo
                    Text(
                      _lusProvisioned
                          ? 'Gestor de Piletería Gustagua'
                          : 'Gestor de Piletería Gustagua · Primera vez',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),

                    const SizedBox(height: GustaguaSpacing.xl),

                    // Email
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: 'Email',
                        hintText: 'piletero@gustagua.com',
                        prefixIcon: const Icon(Icons.email_outlined),
                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(GustaguaRadius.md),
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Ingresa tu email';
                        }
                        if (!value.contains('@')) {
                          return 'Email inválido';
                        }
                        return null;
                      },
                    ),

                    const SizedBox(height: GustaguaSpacing.md),

                    // Password
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _handleLogin(),
                      decoration: InputDecoration(
                        labelText: 'Contraseña',
                        prefixIcon: const Icon(Icons.lock_outlined),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () {
                            setState(() {
                              _obscurePassword = !_obscurePassword;
                            });
                          },
                        ),
                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(GustaguaRadius.md),
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Ingresa tu contraseña';
                        }
                        return null;
                      },
                    ),

                    const SizedBox(height: GustaguaSpacing.lg),

                    // Error message
                    if (_errorMessage != null) ...[
                      _ErrorBanner(message: _errorMessage!),
                      const SizedBox(height: GustaguaSpacing.md),
                    ],

                    // Login button
                    AdaptiveButton(
                      text: 'Entrar',
                      onPressed: _isLoading ? null : _handleLogin,
                      isLoading: _isLoading,
                    ),

                    // Indicador de modo offline
                    if (_lusProvisioned) ...[
                      const SizedBox(height: GustaguaSpacing.lg),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.offline_bolt_outlined,
                            size: 16,
                            color: theme.colorScheme.primary
                                .withValues(alpha: 0.7),
                          ),
                          const SizedBox(width: GustaguaSpacing.xs),
                          Text(
                            'Funciona sin conexión',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.primary
                                  .withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Banner de error con diseño prominente para errores de login.
class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: GustaguaSpacing.md,
        vertical: GustaguaSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(GustaguaRadius.md),
        border: Border.all(
          color: theme.colorScheme.error.withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.error_outline_rounded,
              color: theme.colorScheme.error,
              size: 22,
            ),
          ),
          const SizedBox(width: GustaguaSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onErrorContainer,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
