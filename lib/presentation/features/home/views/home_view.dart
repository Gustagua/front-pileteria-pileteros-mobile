import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/service_locator.dart';
import '../../../../infra/bootstrap/app_initialization_service.dart';
import '../../../widgets/notification_badge.dart';
import '../../hotels/hotels.dart';
import '../../notifications/notifications.dart';
import '../../reports/reports.dart';
import '../../settings/settings.dart';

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
  bool _isSyncing = false;
  int _pendingDraftsCount = 0;

  @override
  void initState() {
    super.initState();
    _loadGreetingName();
    _loadDraftCount();
    // Cargar catálogos necesarios para Home en background
    appInit.ensureCatalogsForHome();
  }

  Future<void> _loadGreetingName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString('user_name');
      if (name != null && name.isNotEmpty && mounted) {
        setState(() => _greetingName = name);
      }
    } catch (_) {
      // Mantener saludo por defecto
    }
  }

  void _loadDraftCount() {
    // Obtener count de drafts en progreso
    final stats = sl.draftService.getAllStats();
    if (mounted) {
      setState(() => _pendingDraftsCount = stats['inProgress'] ?? 0);
    }
  }

  Future<void> _sync() async {
    if (_isSyncing) return;

    setState(() => _isSyncing = true);

    try {
      await sl.syncEngine.syncAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error sincronizando: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.home_outlined),
            SizedBox(width: 8),
            Text('Home'),
          ],
        ),
        centerTitle: false,
        actions: [
          // Badge de notificaciones
          NotificationBadge(
            syncService: sl.notificationSync,
            onTap: () => _navigateToNotifications(context),
          ),
          // Indicador de sync
          if (_isSyncing)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.sync),
              tooltip: 'Sincronizar',
              onPressed: _sync,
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
              // Tarjeta de bienvenida
              _WelcomeCard(name: _greetingName),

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
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => SettingsViewModel(
            authRepository: sl.authRepository,
            catalogRepository: sl.catalogRepository,
            queueRepository: sl.queueRepository,
            syncEngine: sl.syncEngine,
            backgroundSyncService: sl.backgroundSync,
          ),
          child: SettingsView(onSignOut: widget.onSignOut),
        ),
      ),
    );
  }

  void _navigateToNotifications(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => NotificationsViewModel(
            repository: sl.notificationRepository,
            syncService: sl.notificationSync,
            logger: sl.logger,
          ),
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
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final int badgeCount;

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
          // Badge de drafts pendientes
          if (badgeCount > 0)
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
                ),
              ),
            ),
        ],
      ),
    );
  }
}
