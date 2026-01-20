import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../../settings/settings.dart';
import '../viewmodels/home_viewmodel.dart';

/// Pantalla principal con lista de piscinas asignadas.
class HomeView extends StatelessWidget {
  const HomeView({super.key, this.onSignOut});

  final VoidCallback? onSignOut;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => HomeViewModel(
        catalogRepository: sl.catalogRepository,
        authRepository: sl.authRepository,
        syncEngine: sl.syncEngine,
      ),
      child: _HomeViewContent(onSignOut: onSignOut),
    );
  }
}

class _HomeViewContent extends StatelessWidget {
  const _HomeViewContent({this.onSignOut});

  final VoidCallback? onSignOut;

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<HomeViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: Text(viewModel.userName ?? 'Mis Piscinas'),
        actions: [
          if (viewModel.isSyncing)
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
              onPressed: viewModel.sync,
            ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Configuración',
            onPressed: () => _navigateToSettings(context),
          ),
        ],
      ),
      body: _buildBody(context, viewModel),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _onNewReport(context),
        icon: const Icon(Icons.add),
        label: const Text('Nuevo Reporte'),
      ),
    );
  }

  Widget _buildBody(BuildContext context, HomeViewModel viewModel) {
    if (viewModel.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (viewModel.errorMessage != null) {
      return _ErrorView(
        message: viewModel.errorMessage!,
        onRetry: viewModel.loadPiscinas,
      );
    }

    if (viewModel.piscinas.isEmpty) {
      return _EmptyView(onSync: viewModel.sync);
    }

    return RefreshIndicator(
      onRefresh: viewModel.sync,
      child: _PiscinasList(
        piscinas: viewModel.piscinas,
        onPiscinaTap: (piscina) => _onPiscinaTap(context, piscina),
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
          child: SettingsView(onSignOut: onSignOut),
        ),
      ),
    );
  }

  void _onPiscinaTap(BuildContext context, dynamic piscina) {
    // TODO: Navegar a detalle de piscina o crear reporte
  }

  void _onNewReport(BuildContext context) {
    // TODO: Navegar a selección de piscina para nuevo reporte
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView({required this.onSync});

  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.pool_outlined,
              size: 64,
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              'Sin piscinas asignadas',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            Text(
              'Sincroniza para obtener tus piscinas asignadas',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: GustaguaSpacing.lg),
            OutlinedButton.icon(
              onPressed: onSync,
              icon: const Icon(Icons.sync),
              label: const Text('Sincronizar'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: Theme.of(context).colorScheme.error.withValues(alpha: 0.7),
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              'Error',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            Text(
              message,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: GustaguaSpacing.lg),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PiscinasList extends StatelessWidget {
  const _PiscinasList({
    required this.piscinas,
    required this.onPiscinaTap,
  });

  final List<dynamic> piscinas;
  final void Function(dynamic) onPiscinaTap;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.only(
        top: GustaguaSpacing.sm,
        bottom: GustaguaSpacing.xxl + 60, // Espacio para FAB
      ),
      itemCount: piscinas.length,
      itemBuilder: (context, index) {
        final piscina = piscinas[index];
        return PiscinaCard(
          nombre: piscina.nombre ?? 'Sin nombre',
          cliente: piscina.cuentaNombre ?? 'Sin cliente',
          onTap: () => onPiscinaTap(piscina),
        );
      },
    );
  }
}

/// Card para mostrar una piscina en la lista.
class PiscinaCard extends StatelessWidget {
  const PiscinaCard({
    super.key,
    required this.nombre,
    required this.cliente,
    this.ultimoReporte,
    this.onTap,
  });

  final String nombre;
  final String cliente;
  final DateTime? ultimoReporte;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(
        horizontal: GustaguaSpacing.md,
        vertical: GustaguaSpacing.xs,
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(GustaguaRadius.md),
        child: Padding(
          padding: const EdgeInsets.all(GustaguaSpacing.md),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primaryContainer
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(GustaguaRadius.sm),
                ),
                child: Icon(
                  Icons.pool,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(width: GustaguaSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nombre,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      cliente,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    if (ultimoReporte != null) ...[
                      const SizedBox(height: GustaguaSpacing.xs),
                      Text(
                        'Último reporte: ${_formatDate(ultimoReporte!)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year}';
  }
}
