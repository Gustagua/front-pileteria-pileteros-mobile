import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/service_locator.dart';
import '../../hotels/hotels.dart';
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

  @override
  void initState() {
    super.initState();
    _loadGreetingName();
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
          padding: const EdgeInsets.all(GustaguaSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Tarjeta de bienvenida
              _WelcomeCard(name: _greetingName),

              const SizedBox(height: GustaguaSpacing.lg),

              // Título de sección
              Text(
                'Acciones principales',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: GustaguaSpacing.md),

              // Grid de acciones
              Expanded(
                child: GridView.count(
                  crossAxisCount: 2,
                  childAspectRatio: 1.0,
                  mainAxisSpacing: GustaguaSpacing.md,
                  crossAxisSpacing: GustaguaSpacing.md,
                  children: [
                    _ActionCard(
                      icon: Icons.add_circle,
                      title: 'Nuevo Reporte',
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
          ),
          child: SettingsView(onSignOut: widget.onSignOut),
        ),
      ),
    );
  }

  void _navigateToNewReport(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const HotelsListView(),
      ),
    );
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

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Row(
          children: [
            // Logo/Mark
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(GustaguaRadius.md),
              ),
              child: Icon(
                Icons.pool,
                size: 32,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: GustaguaSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Buen día, $name',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Bienvenido al Gestor de Mantenimiento Gustagua',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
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

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(GustaguaSpacing.md),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 48,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: GustaguaSpacing.sm),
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
      ),
    );
  }
}
