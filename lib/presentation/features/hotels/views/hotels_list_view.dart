import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../../pools/pools.dart';
import '../../reports/reports.dart';
import '../viewmodels/hotels_list_viewmodel.dart';

/// Vista de lista de hoteles/cuentas.
///
/// Muestra las cuentas como cards de hotel (similar a legacy).
/// Al seleccionar una cuenta, navega a PoolsListView.
class HotelsListView extends StatelessWidget {
  const HotelsListView({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => HotelsListViewModel(
        catalogRepository: sl.catalogRepository,
      ),
      child: const _HotelsListContent(),
    );
  }
}

class _HotelsListContent extends StatelessWidget {
  const _HotelsListContent();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<HotelsListViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(
              Icons.hotel,
              color: theme.appBarTheme.foregroundColor,
            ),
            const SizedBox(width: 8),
            const Text('Hoteles'),
          ],
        ),
      ),
      body: _buildBody(context, theme, viewModel),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    HotelsListViewModel viewModel,
  ) {
    switch (viewModel.state) {
      case HotelsState.initial:
      case HotelsState.loading:
        return const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Preparando datos...'),
              SizedBox(height: 8),
              Text(
                'Cargando catálogos en segundo plano',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        );

      case HotelsState.error:
        return _buildError(context, theme, viewModel);

      case HotelsState.loaded:
        return _buildList(context, theme, viewModel);
    }
  }

  Widget _buildError(
    BuildContext context,
    ThemeData theme,
    HotelsListViewModel viewModel,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: 16),
            Text(
              'Error al cargar hoteles',
              style: theme.textTheme.titleLarge?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              viewModel.errorMessage ?? 'Error desconocido',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: viewModel.refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    ThemeData theme,
    HotelsListViewModel viewModel,
  ) {
    final cuentas = viewModel.cuentas;

    if (cuentas.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.hotel_outlined,
                size: 64,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
              ),
              const SizedBox(height: 16),
              Text(
                'No hay hoteles disponibles',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Intenta actualizar la lista',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: viewModel.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.all(16.0),
        itemCount: cuentas.length,
        itemBuilder: (context, index) {
          final cuenta = cuentas[index];
          final piscinasCount = viewModel.piscinaCountByCuenta(cuenta.id);
          return _HotelCard(
            cuenta: cuenta,
            piscinasCount: piscinasCount,
            onTap: () => _navigateToPoolsList(context, viewModel, cuenta),
          );
        },
      ),
    );
  }

  void _navigateToPoolsList(
    BuildContext context,
    HotelsListViewModel viewModel,
    Cuenta cuenta,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => PoolsListViewModel(
            catalogRepository: sl.catalogRepository,
            reportRepository: sl.reportRepository,
            cuentaId: cuenta.id,
          ),
          child: PoolsListView(
            cuentaNombre: cuenta.nombre,
            onPiscinaSelected: (piscina) => _navigateToReportForm(context, piscina),
          ),
        ),
      ),
    );
  }

  void _navigateToReportForm(BuildContext context, Piscina piscina) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => ReportFormViewModel(
            piscinaId: piscina.id.toString(),
            catalogRepository: sl.catalogRepository,
            reportRepository: sl.reportRepository,
          ),
          child: ReportFormView(
            onSubmitted: () {
              // Volver al home después de enviar
              Navigator.of(context).popUntil((route) => route.isFirst);
            },
          ),
        ),
      ),
    );
  }
}

/// Card de hotel (similar a legacy).
class _HotelCard extends StatelessWidget {
  const _HotelCard({
    required this.cuenta,
    required this.piscinasCount,
    required this.onTap,
  });

  final Cuenta cuenta;
  final int piscinasCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AdaptiveCard(
      margin: const EdgeInsets.only(bottom: 16.0),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Imagen placeholder del hotel
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            child: Container(
              height: 120,
              width: double.infinity,
              color: theme.colorScheme.surfaceContainerHighest,
              child: Icon(
                Icons.hotel,
                size: 50,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),

          // Información del hotel
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.hotel,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        cuenta.nombre,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),

                // Dirección si existe
                if (cuenta.direccion != null) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        size: 16,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          cuenta.direccion!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],

                const SizedBox(height: 8),

                // Contador de piscinas
                Row(
                  children: [
                    Icon(
                      Icons.pool,
                      size: 16,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '$piscinasCount piscina${piscinasCount != 1 ? 's' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // Botón de acción
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      'Ver piscinas',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.arrow_forward,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
