import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/pools_list_viewmodel.dart';

/// Estado de reporte de una piscina.
enum ReportState {
  notStarted,
  inProgress,
  completed,
}

/// Vista de lista de piscinas de una cuenta.
///
/// Muestra las piscinas asignadas con indicadores de estado de reporte
/// y permite navegar al formulario de reporte.
class PoolsListView extends StatelessWidget {
  const PoolsListView({
    super.key,
    required this.cuentaNombre,
    this.onPiscinaSelected,
  });

  final String cuentaNombre;
  final void Function(Piscina piscina)? onPiscinaSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<PoolsListViewModel>();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          children: [
            Icon(
              Icons.pool,
              color: theme.appBarTheme.foregroundColor,
              size: 24,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Piscinas - $cuentaNombre',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () {
              // TODO: Navegar a settings
            },
          ),
        ],
      ),
      body: _buildBody(context, theme, viewModel),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    PoolsListViewModel viewModel,
  ) {
    switch (viewModel.state) {
      case PoolsState.initial:
      case PoolsState.loading:
        return const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: GustaguaSpacing.md),
              Text('Cargando piscinas...'),
            ],
          ),
        );

      case PoolsState.error:
        return _buildError(context, theme, viewModel);

      case PoolsState.loaded:
        return _buildList(context, theme, viewModel);
    }
  }

  Widget _buildError(
    BuildContext context,
    ThemeData theme,
    PoolsListViewModel viewModel,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              'Error al cargar piscinas',
              style: theme.textTheme.titleLarge?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            Text(
              viewModel.errorMessage ?? 'Error desconocido',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: GustaguaSpacing.lg),
            AdaptiveButton(
              text: 'Reintentar',
              onPressed: viewModel.refresh,
              icon: Icons.refresh,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    ThemeData theme,
    PoolsListViewModel viewModel,
  ) {
    if (viewModel.piscinas.isEmpty) {
      return _buildEmptyState(context, theme);
    }

    return RefreshIndicator(
      onRefresh: viewModel.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        itemCount: viewModel.piscinas.length,
        itemBuilder: (context, index) {
          final piscina = viewModel.piscinas[index];
          return _buildPoolCard(context, theme, piscina, viewModel);
        },
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.pool_outlined,
              size: 64,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              'No hay piscinas disponibles',
              style: theme.textTheme.titleLarge?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            Text(
              'Este hotel no tiene piscinas registradas',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPoolCard(
    BuildContext context,
    ThemeData theme,
    Piscina piscina,
    PoolsListViewModel viewModel,
  ) {
    // TODO: Obtener estado real del reporte desde viewModel
    const state = ReportState.notStarted;

    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onPiscinaSelected?.call(piscina),
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Imagen placeholder de la piscina
                _buildPoolImage(context, theme, piscina),

                // Información de la piscina
                Padding(
                  padding: const EdgeInsets.all(GustaguaSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.pool,
                            color: GustaguaColors.primaryCyan,
                            size: 24,
                          ),
                          const SizedBox(width: GustaguaSpacing.sm),
                          Expanded(
                            child: Text(
                              piscina.nombre,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),

                      // Ubicación si existe
                      if (piscina.ubicacion?.isNotEmpty == true) ...[
                        const SizedBox(height: GustaguaSpacing.xs),
                        Row(
                          children: [
                            Icon(
                              Icons.location_on_outlined,
                              size: 16,
                              color: theme.colorScheme.onSurface
                                  .withValues(alpha: 0.7),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                piscina.ubicacion!,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurface
                                      .withValues(alpha: 0.7),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],

                      // Litros si existe
                      if (piscina.litros != null) ...[
                        const SizedBox(height: GustaguaSpacing.xs),
                        Row(
                          children: [
                            Icon(
                              Icons.water_drop_outlined,
                              size: 16,
                              color: theme.colorScheme.onSurface
                                  .withValues(alpha: 0.7),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${_formatLitros(piscina.litros!)} litros',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.7),
                              ),
                            ),
                          ],
                        ),
                      ],

                      const SizedBox(height: GustaguaSpacing.sm),

                      // Botón de acción
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            _getActionText(state),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: GustaguaColors.primaryCyan,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.arrow_forward,
                            size: 18,
                            color: GustaguaColors.primaryCyan,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),

            // Icono de estado en esquina superior derecha
            if (state != ReportState.notStarted)
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _getStateColor(state, theme).withValues(alpha: 0.3),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(
                    _getStateIcon(state),
                    size: 20,
                    color: _getStateColor(state, theme),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPoolImage(
    BuildContext context,
    ThemeData theme,
    Piscina piscina,
  ) {
    return Container(
      height: 120,
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            GustaguaColors.primaryCyan.withValues(alpha: 0.3),
            GustaguaColors.primaryCyan.withValues(alpha: 0.1),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.pool,
          size: 48,
          color: GustaguaColors.primaryCyan.withValues(alpha: 0.5),
        ),
      ),
    );
  }

  String _formatLitros(int litros) {
    if (litros >= 1000000) {
      return '${(litros / 1000000).toStringAsFixed(1)}M';
    } else if (litros >= 1000) {
      return '${(litros / 1000).toStringAsFixed(0)}K';
    }
    return litros.toString();
  }

  IconData _getStateIcon(ReportState state) {
    switch (state) {
      case ReportState.notStarted:
        return Icons.circle_outlined;
      case ReportState.inProgress:
        return Icons.edit_outlined;
      case ReportState.completed:
        return Icons.check_circle;
    }
  }

  Color _getStateColor(ReportState state, ThemeData theme) {
    switch (state) {
      case ReportState.notStarted:
        return theme.colorScheme.onSurface.withValues(alpha: 0.5);
      case ReportState.inProgress:
        return theme.brightness == Brightness.dark
            ? Colors.orange.shade300
            : Colors.orange.shade700;
      case ReportState.completed:
        return theme.brightness == Brightness.dark
            ? Colors.green.shade300
            : Colors.green.shade700;
    }
  }

  String _getActionText(ReportState state) {
    switch (state) {
      case ReportState.notStarted:
        return 'Crear reporte';
      case ReportState.inProgress:
        return 'Continuar reporte';
      case ReportState.completed:
        return 'Reporte completado';
    }
  }
}
