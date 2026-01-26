import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/pools_list_viewmodel.dart';

/// Vista de lista de piscinas de una cuenta.
///
/// Muestra las piscinas asignadas con indicadores de estado de reporte
/// y permite navegar al formulario de reporte.
/// 
/// Detecta cuando todos los reportes están completados y muestra
/// una animación de éxito antes de navegar al menú principal.
class PoolsListView extends StatefulWidget {
  const PoolsListView({
    super.key,
    required this.cuentaNombre,
    this.onPiscinaSelected,
  });

  final String cuentaNombre;
  final void Function(Piscina piscina)? onPiscinaSelected;

  @override
  State<PoolsListView> createState() => PoolsListViewState();
}

/// State de PoolsListView.
/// 
/// Expuesto públicamente para permitir llamar a [checkAllReportsCompleted]
/// desde el padre mediante GlobalKey.
class PoolsListViewState extends State<PoolsListView> {
  /// Verifica si todos los reportes están completados y muestra animación.
  /// 
  /// Se llama después de refrescar la lista de piscinas al volver del formulario.
  /// Si todos están completados, muestra overlay de éxito y navega al home.
  void checkAllReportsCompleted() {
    final viewModel = context.read<PoolsListViewModel>();
    final total = viewModel.piscinas.length;
    final completed = viewModel.completedCount;

    if (total > 0 && completed >= total) {
      _showSuccessAnimationAndNavigate();
    }
  }

  Future<void> _showSuccessAnimationAndNavigate() async {
    if (!mounted) return;

    // Limpiar drafts completados de la cuenta (las imágenes se mantienen en cola)
    final viewModel = context.read<PoolsListViewModel>();
    await viewModel.clearCompletedDrafts();

    if (!mounted) return;

    // Mostrar overlay con animación de éxito
    final overlay = Overlay.of(context);
    late OverlayEntry overlayEntry;

    overlayEntry = OverlayEntry(
      builder: (context) => _SuccessAnimationOverlay(
        onComplete: () {
          overlayEntry.remove();
          if (mounted) {
            // Navegar al home (pop hasta la primera ruta)
            Navigator.of(context).popUntil((route) => route.isFirst);
          }
        },
      ),
    );

    overlay.insert(overlayEntry);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<PoolsListViewModel>();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop) {
          final shouldPop = await _handleBackPress(viewModel);
          if (shouldPop && context.mounted) {
            Navigator.of(context).pop();
          }
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () async {
              final shouldPop = await _handleBackPress(viewModel);
              if (shouldPop && context.mounted) {
                Navigator.of(context).pop();
              }
            },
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
                  'Piscinas - ${widget.cuentaNombre}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // Indicador de progreso del día
              if (viewModel.state == PoolsState.loaded &&
                  viewModel.piscinas.isNotEmpty)
                _buildProgressBadge(context, theme, viewModel),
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
      ),
    );
  }

  /// Maneja el botón back/gesto de retroceso.
  /// 
  /// Casos:
  /// 1. Todos sin iniciar: salir sin preguntar
  /// 2. Hay reportes en progreso: preguntar si descartar
  /// 3. Algunos completados, otros sin iniciar: preguntar si salir sin terminar
  /// 4. Todos completados: salir normalmente
  Future<bool> _handleBackPress(PoolsListViewModel viewModel) async {
    final inProgressCount = viewModel.inProgressCount;
    final completedCount = viewModel.completedCount;
    final totalPools = viewModel.piscinas.length;

    // Caso 1: Todos los reportes en estado 0 (notStarted) - salir sin problemas
    if (inProgressCount == 0 && completedCount == 0) {
      return true; // Salir directamente
    }

    // Caso 2: Hay reportes en estado 1 (inProgress) - preguntar para descartar
    if (inProgressCount > 0) {
      final shouldDiscard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Reportes en Progreso'),
          content: Text(
            'Tienes $inProgressCount reportes sin completar. '
            '¿Qué deseas hacer?\n\n'
            '• Continuar: Volver para terminar los reportes\n'
            '• Descartar reportes: Eliminar todos los reportes en progreso',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: Colors.red,
              ),
              child: const Text('Descartar reportes'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Continuar'),
            ),
          ],
        ),
      );

      if (shouldDiscard == true) {
        // Limpiar TODOS los reportes (en progreso + completados)
        await viewModel.clearAllDrafts();
        // Recargar estados después de limpiar
        await viewModel.refresh();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Todos los reportes han sido descartados'),
              backgroundColor: Colors.orange,
              duration: Duration(seconds: 2),
            ),
          );
        }
        return true; // Permitir salir
      }

      return false; // No salir, continuar trabajando
    }

    // Caso 3: Algunos reportes completados y otros no iniciados
    if (completedCount > 0 && completedCount < totalPools) {
      final shouldExit = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Reportes Incompletos'),
          content: Text(
            'Has completado $completedCount de $totalPools reportes.\n'
            '¿Deseas salir sin terminar los restantes?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: Colors.red,
              ),
              child: const Text('Salir sin terminar'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Continuar'),
            ),
          ],
        ),
      );

      if (shouldExit == true) {
        // Limpiar TODOS los reportes antes de salir
        await viewModel.clearAllDrafts();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Reportes descartados'),
              backgroundColor: Colors.orange,
              duration: Duration(seconds: 2),
            ),
          );
        }
        return true; // Permitir salir
      }

      return false; // No salir, continuar trabajando
    }

    // Caso 4: Todos completados - salir normalmente
    return true;
  }

  /// Badge que muestra el progreso del día (completados/total).
  Widget _buildProgressBadge(
    BuildContext context,
    ThemeData theme,
    PoolsListViewModel viewModel,
  ) {
    final total = viewModel.piscinas.length;
    final completed = viewModel.completedCount;
    final allDone = completed == total;

    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: allDone
            ? GustaguaColors.success.withValues(alpha: 0.15)
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: allDone
              ? GustaguaColors.success
              : theme.colorScheme.outline.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            allDone ? Icons.check_circle : Icons.pending_outlined,
            size: 14,
            color: allDone ? GustaguaColors.success : GustaguaColors.primaryCyan,
          ),
          const SizedBox(width: 4),
          Text(
            '$completed/$total',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: allDone ? GustaguaColors.success : GustaguaColors.primaryCyan,
            ),
          ),
        ],
      ),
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
    // Obtener estado real del reporte desde viewModel
    final state = viewModel.getReportState(piscina.id.toString());

    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => widget.onPiscinaSelected?.call(piscina),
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
                          const Icon(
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
                          const Icon(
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
            if (state != PiscinaReportState.notStarted)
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

  IconData _getStateIcon(PiscinaReportState state) {
    switch (state) {
      case PiscinaReportState.notStarted:
        return Icons.circle_outlined;
      case PiscinaReportState.inProgress:
        return Icons.edit_outlined;
      case PiscinaReportState.completed:
        return Icons.check_circle;
    }
  }

  Color _getStateColor(PiscinaReportState state, ThemeData theme) {
    switch (state) {
      case PiscinaReportState.notStarted:
        return theme.colorScheme.onSurface.withValues(alpha: 0.5);
      case PiscinaReportState.inProgress:
        return theme.brightness == Brightness.dark
            ? Colors.orange.shade300
            : Colors.orange.shade700;
      case PiscinaReportState.completed:
        return GustaguaColors.success;
    }
  }

  String _getActionText(PiscinaReportState state) {
    switch (state) {
      case PiscinaReportState.notStarted:
        return 'Crear reporte';
      case PiscinaReportState.inProgress:
        return 'Continuar reporte';
      case PiscinaReportState.completed:
        return 'Reporte completado';
    }
  }
}

/// Widget overlay para la animación de éxito cuando todos los reportes
/// han sido completados.
class _SuccessAnimationOverlay extends StatefulWidget {
  const _SuccessAnimationOverlay({required this.onComplete});

  final VoidCallback onComplete;

  @override
  State<_SuccessAnimationOverlay> createState() =>
      _SuccessAnimationOverlayState();
}

class _SuccessAnimationOverlayState extends State<_SuccessAnimationOverlay>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );

    _scaleAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.6, curve: Curves.elasticOut),
    ));

    _fadeAnimation = Tween<double>(
      begin: 1.0,
      end: 0.0,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.7, 1.0, curve: Curves.easeInOut),
    ));

    _controller.forward().then((_) {
      widget.onComplete();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: Colors.black.withValues(alpha: 0.7),
      child: Center(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            return FadeTransition(
              opacity: _fadeAnimation,
              child: ScaleTransition(
                scale: _scaleAnimation,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 150,
                      height: 150,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 20,
                            spreadRadius: 5,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.check_circle,
                        color: GustaguaColors.success,
                        size: 80,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.2),
                            blurRadius: 10,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Text(
                        '¡Todos los reportes han sido completados!',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: GustaguaColors.success,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
