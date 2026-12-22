import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../settings/settings.dart';
import '../viewmodels/pools_list_viewmodel.dart';
import '../viewmodels/visita_viewmodel.dart';
import 'check_out_bottom_sheet.dart';
import 'visita_active_card.dart';
import '../widgets/pool_card.dart';
import '../widgets/success_animation_overlay.dart';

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
      builder: (context) => SuccessAnimationOverlay(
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
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _showCheckOut(context, viewModel);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Row(
            children: [
              Expanded(
                child: Text(
                  widget.cuentaNombre,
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
              onPressed: () => SettingsView.navigateTo(context),
            ),
          ],
        ),
        body: _buildBody(context, theme, viewModel),
        floatingActionButton: _buildCheckOutFab(context, theme, viewModel),
      ),
    );
  }

  /// FAB para registrar salida del hotel.
  ///
  /// Se muestra solo si hay una visita activa.
  /// Si hay piletas pendientes o borradores, pide confirmación.
  Widget? _buildCheckOutFab(
    BuildContext context,
    ThemeData theme,
    PoolsListViewModel viewModel,
  ) {
    // Solo mostrar si hay VisitaViewModel con visita activa
    final visitaVm = context.watch<VisitaViewModel>();
    if (!visitaVm.hasVisitaActiva) return null;

    final allCompleted = viewModel.completedCount == viewModel.piscinas.length &&
        viewModel.piscinas.isNotEmpty;

    return FloatingActionButton.extended(
      onPressed: () => _showCheckOut(context, viewModel),
      backgroundColor:
          allCompleted ? GustaguaColors.success : GustaguaColors.primaryCyan,
      icon: const Icon(Icons.logout_rounded),
      label: const Text('Registrar Salida'),
    );
  }

  /// Muestra el bottom sheet de salida.
  Future<void> _showCheckOut(
    BuildContext context,
    PoolsListViewModel viewModel,
  ) async {
    final total = viewModel.piscinas.length;
    final completed = viewModel.completedCount;
    final drafts = viewModel.inProgressCount;
    final pending = total - completed - drafts;

    final success = await CheckOutBottomSheet.show(
      context,
      cuentaNombre: widget.cuentaNombre,
      pendingPools: pending,
      draftsCount: drafts,
      completedCount: completed,
      totalPools: total,
    );

    if (success && mounted) {
      // Limpiar todos los drafts de la cuenta al registrar salida
      await viewModel.clearAllDrafts();

      // Salida registrada: mostrar snackbar y volver
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Salida registrada correctamente'),
          backgroundColor: GustaguaColors.success,
          duration: Duration(seconds: 2),
        ),
      );
      // Navegar al home
      if (!context.mounted) return;
      Navigator.of(context).pop(true);
    }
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
        // +1 para la tarjeta de visita activa al inicio
        itemCount: viewModel.piscinas.length + 1,
        itemBuilder: (context, index) {
          // Primer item: tarjeta de visita activa
          if (index == 0) {
            return const VisitaActiveCard();
          }
          final piscina = viewModel.piscinas[index - 1];
          return PoolCard(
            piscina: piscina,
            state: viewModel.getReportState(piscina.id.toString()),
            syncGroup: viewModel.syncGroupOfToday(piscina.id.toString()),
            onTap: () => widget.onPiscinaSelected?.call(piscina),
          );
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
}
