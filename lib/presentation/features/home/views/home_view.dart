import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/service_locator.dart';
import '../../../../infra/bootstrap/app_initialization_service.dart';
import '../../../../infra/sync/foreground/app_back_gateway.dart';
import '../../../../infra/sync/foreground/background_upload_preference.dart';
import '../../../widgets/background_upload_notice_dialog.dart';
import '../../../widgets/drafts_recovery_dialog.dart';
import '../../../widgets/keep_uploading_on_back.dart';
import '../../../widgets/notification_badge.dart';
import '../../../widgets/original_photo_notice_dialog.dart';
import '../../../widgets/sync_store_notice_dialog.dart';
import '../../hotels/hotels.dart';
import '../../notifications/notifications.dart';
import '../../notifications/viewmodels/supervisor_visits_viewmodel.dart';
import '../../reports/reports.dart';
import '../../settings/settings.dart';
import '../../sync/open_sync_screen.dart';
import '../../sync/sync.dart';

/// Pantalla principal - Dashboard con navegación a secciones.
///
/// Flujo de navegación:
/// - "Nuevo Reporte" → HotelsListView → PoolsListView → ReportFormView
/// - "Ver Reportes" → ReportsListView
/// - Settings → SettingsView
class HomeView extends StatefulWidget {
  const HomeView({super.key, this.onSignOut});

  final VoidCallback? onSignOut;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  String _greetingName = 'Piletero';
  int _pendingDraftsCount = 0;
  bool _hasActiveSession = false;
  bool _needsRelogin = false;
  StreamSubscription<AuthState>? _authStateSub;
  StreamSubscription<BackgroundUploadFailure>? _uploadFallbackSub;
  StreamSubscription<void>? _originalPhotoSub;

  @override
  void initState() {
    super.initState();
    // La app apagó sola la subida en segundo plano (mobile#90): se avisa en el
    // momento, estés en la pantalla que estés.
    _uploadFallbackSub = sl.backgroundUploadFallbacks.listen(
      (_) => unawaited(_noticeBackgroundUploadOff()),
    );
    // Una foto sacada de nuevo que no se envió (mobile#147): igual, al momento.
    _originalPhotoSub = sl.originalPhotoNotices.listen(
      (_) => unawaited(_noticeOriginalPhoto()),
    );
    _loadGreetingName();
    _loadDraftCount();
    _checkAuthState();
    // Cargar catálogos necesarios para Home en background
    appInit.ensureCatalogsForHome();
    WidgetsBinding.instance.addPostFrameCallback((_) => _noticeDraftsRecovery());
  }

  /// Muestra el aviso de borradores apartados si hay uno pendiente (D-20). La
  /// marca persiste hasta que el piletero toca «Entendido».
  void _noticeDraftsRecovery() {
    unawaited(_showStartupNotices());
  }

  /// Los avisos de arranque, de a uno: primero el de borradores apartados (D-20)
  /// y después el del almacén de envíos apartado (SYNC-26, P1). Cada marca
  /// persiste hasta que el piletero toca «Entendido».
  Future<void> _showStartupNotices() async {
    if (!mounted) return;
    final draftsStore = sl.draftsRecoveryNoticeStore;
    if (draftsStore != null) {
      await showPendingDraftsRecoveryNotice(context, draftsStore);
    }
    if (!mounted) return;
    final syncStore = sl.syncStoreNoticeStore;
    if (syncStore != null) {
      await showPendingSyncStoreNotice(context, syncStore);
    }
    // Un apagado automático de la subida en segundo plano que pasó con la app
    // cerrada o mientras no se veía Home.
    await _noticeBackgroundUploadOff();
    await _noticeOriginalPhoto();
  }

  Future<void> _noticeOriginalPhoto() async {
    final store = sl.originalPhotoNoticeStore;
    final userId = sl.authRepository.currentUserId;
    if (!mounted || store == null || userId == null) return;
    await showPendingOriginalPhotoNotice(context, store, userId);
  }

  Future<void> _noticeBackgroundUploadOff() async {
    if (!mounted) return;
    await showPendingBackgroundUploadNotice(
      context,
      sl.backgroundUploadPreference,
    );
  }

  @override
  void dispose() {
    _authStateSub?.cancel();
    unawaited(_uploadFallbackSub?.cancel());
    unawaited(_originalPhotoSub?.cancel());
    super.dispose();
  }

  void _checkAuthState() {
    final authRepo = sl.authRepository;
    // Verificar si necesita re-login (worker token revocado)
    if (authRepo.syncState == AuthState.unsynced &&
        authRepo.syncStateReason == AuthStateReason.workerTokenRevoked) {
      setState(() => _needsRelogin = true);
    }

    // Escuchar cambios para actualizar el estado
    _authStateSub = authRepo.watchSyncState().listen((state) {
      if (mounted) {
        final needsRelogin = state == AuthState.unsynced &&
            authRepo.syncStateReason == AuthStateReason.workerTokenRevoked;
        setState(() => _needsRelogin = needsRelogin);
      }
    });
  }

  Future<void> _loadGreetingName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString('user_name');
      if (name != null && name.isNotEmpty && mounted) {
        setState(() => _greetingName = name);
      }
    } catch (e) {
      // Mantener saludo por defecto
      sl.logIgnored('home_greeting_name', e);
    }
  }

  void _loadDraftCount() {
    // Defensiva: si HomeView se monta antes de que `initForHome` haya
    // terminado (race en iOS fresh install), `sl.draftService` y
    // `sl.visitaStateCache` son `late final` no inicializados y tocarlos
    // lanza LateInitializationError (crash nativo en release).
    try {
      final stats = sl.draftService.getAllStats();
      final hasVisitaActiva = sl.visitaStateCache.hasVisitaActiva;
      if (mounted) {
        setState(() {
          _pendingDraftsCount = stats['inProgress'] ?? 0;
          _hasActiveSession = hasVisitaActiva;
        });
      }
    } catch (e) {
      sl.logger.warn('HomeView: loadDraftCount falló', ctx: {
        'event': 'home_load_draft_count_error',
        'error': e.toString(),
      });
      // No re-tirar: HomeView puede renderizar con counts en 0 mientras
      // el resto del bootstrap termina.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Con subidas en curso, Atrás deja la app en segundo plano (mobile#70).
    return KeepUploadingOnBack(
      uploading: sl.uploadServiceRunning,
      gateway: const PluginAppBackGateway(),
      child: _buildScaffold(context, theme),
    );
  }

  Widget _buildScaffold(BuildContext context, ThemeData theme) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Home'),
        centerTitle: false,
        actions: [
          // Badge de notificaciones
          NotificationBadge(
            syncService: sl.notificationSync,
            onTap: () => _navigateToNotifications(context),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Configuración',
            onPressed: () => _navigateToSettings(context),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Banner de re-login si el worker token fue revocado
              if (_needsRelogin) ...[
                _ReloginBanner(onRelogin: () => widget.onSignOut?.call()),
                const SizedBox(height: 16),
              ],

              // Tarjeta de bienvenida
              _WelcomeCard(name: _greetingName),

              const SizedBox(height: 16),

              // Estado real del envío: «Todo enviado», «Enviando 3 de 8
              // fotos», «Sin conexión: 2 reportes esperan», «Necesita atención».
              SyncIndicatorSlot(
                resolve: () => sl.syncStatus,
                onTap: () => openSyncScreen(context),
              ),

              const SizedBox(height: 24),

              // Título de sección
              Text(
                'Acciones principales',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 16),

              // Grid de acciones
              Expanded(
                child: GridView.count(
                  crossAxisCount: 2,
                  childAspectRatio: 1.0,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 16,
                  children: [
                    _ActionCardWithBadge(
                      icon: Icons.add_circle,
                      title: 'Nuevo Reporte',
                      badgeCount: _pendingDraftsCount,
                      showBadgeWhenZero: _hasActiveSession,
                      onTap: () => _navigateToNewReport(context),
                    ),
                    _ActionCard(
                      icon: Icons.list_alt,
                      title: 'Ver Reportes',
                      onTap: () => _navigateToReports(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _navigateToSettings(BuildContext context) {
    SettingsView.navigateTo(context, onSignOut: widget.onSignOut);
  }

  void _navigateToNotifications(BuildContext context) {
    final supervisorVm = context.read<SupervisorVisitsViewModel?>();

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MultiProvider(
          providers: [
            ChangeNotifierProvider(
              create: (_) => NotificationsViewModel(
                repository: sl.notificationRepository,
                syncService: sl.notificationSync,
                logger: sl.logger,
              ),
            ),
            ChangeNotifierProvider<SupervisorVisitsViewModel?>.value(
              value: supervisorVm,
            ),
          ],
          child: const NotificationsListView(),
        ),
      ),
    );
  }

  void _navigateToNewReport(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const HotelsListView(),
      ),
    ).then((_) {
      // Al volver, refrescar el count de drafts
      _loadDraftCount();
    });
  }

  void _navigateToReports(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ReportsListView(),
      ),
    );
  }
}

/// Tarjeta de bienvenida con logo y saludo.
class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AdaptiveCard(
      margin: EdgeInsets.zero,
      child: Row(
        children: [
          // Logo/Mark de Gustagua
          const SizedBox(
            width: 72,
            height: 72,
            child: GustaguaLogo.mark(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Buen día, $name',
                  style: theme.textTheme.titleLarge,
                ),
                Text(
                  'Bienvenido al Gestor de Mantenimiento Gustagua',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Tarjeta de acción para el grid.
class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AdaptiveCard(
      margin: EdgeInsets.zero,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 48,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// Tarjeta de acción con badge para drafts pendientes.
class _ActionCardWithBadge extends StatelessWidget {
  const _ActionCardWithBadge({
    required this.icon,
    required this.title,
    required this.onTap,
    this.badgeCount = 0,
    this.showBadgeWhenZero = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final int badgeCount;
  final bool showBadgeWhenZero;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AdaptiveCard(
      margin: EdgeInsets.zero,
      onTap: onTap,
      child: Stack(
        children: [
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 48,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          // Badge de drafts pendientes o sesión activa
          if (badgeCount > 0 || showBadgeWhenZero)
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: GustaguaColors.warning,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.edit,
                      size: 12,
                      color: Colors.white,
                    ),
                    if (badgeCount > 0) ...[
                      const SizedBox(width: 4),
                      Text(
                        '$badgeCount',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Banner de re-login cuando el worker token fue revocado.
class _ReloginBanner extends StatelessWidget {
  const _ReloginBanner({required this.onRelogin});

  final VoidCallback onRelogin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AdaptiveCard(
      margin: EdgeInsets.zero,
      color: Colors.orange.shade50,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: Colors.orange.shade700,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Sesión expirada',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: Colors.orange.shade900,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Tu sesión ha expirado. Puedes seguir trabajando en modo offline, pero necesitás volver a iniciar sesión para sincronizar.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: Colors.orange.shade800,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: AdaptiveButton(
              text: 'Iniciar sesión',
              onPressed: onRelogin,
              type: AdaptiveButtonType.primary,
            ),
          ),
        ],
      ),
    );
  }
}
