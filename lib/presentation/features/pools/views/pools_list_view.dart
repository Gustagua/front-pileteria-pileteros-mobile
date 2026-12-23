import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../retired/unavailable_hotel_card.dart';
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
    this.openCheckOut = false,
  });

  final String cuentaNombre;
  final void Function(Piscina piscina)? onPiscinaSelected;

  /// Abre el aviso de salida apenas se cargan las piscinas: se llegó desde
  /// «Visita activa en otro hotel» para registrar esta salida (mobile#149).
  final bool openCheckOut;

  @override
  State<PoolsListView> createState() => PoolsListViewState();
}

/// State de PoolsListView.
/// 
/// Expuesto públicamente para permitir llamar a [checkAllReportsCompleted]
/// desde el padre mediante GlobalKey.
class PoolsListViewState extends State<PoolsListView> {
  /// Las piscinas que «Seguir con los reportes» marcó como «falta terminar».
  /// Solo se muestran las que todavía tienen un borrador sin terminar.
  Set<String> _highlighted = const <String>{};

  /// El aviso de salida está abierto (o abriéndose): un segundo toque en
  /// «Registrar Salida» o en Atrás no abre otro encima.
  bool _checkOutOpen = false;

  /// El aviso de salida pedido con `openCheckOut` se abre una sola vez.
  bool _checkOutRequested = false;

  /// Verifica si todos los reportes están completados y muestra animación.
  /// 
  /// Se llama después de refrescar la lista de piscinas al volver del formulario.
  /// Si todos están completados, muestra overlay de éxito y navega al home.
  void checkAllReportsCompleted() {
    final viewModel = context.read<PoolsListViewModel>();
    // Sin hotel disponible no hay nada que terminar: queda registrar la salida.
    if (viewModel.isHotelUnavailable) return;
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
    _openRequestedCheckOut(viewModel);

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
                  !viewModel.isHotelUnavailable &&
                  viewModel.piscinas.isNotEmpty)
                _buildProgressBadge(context, theme, viewModel),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Configuración',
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
    // Con el hotel no disponible, el botón va en el aviso, no flotando.
    if (!visitaVm.hasVisitaActiva || viewModel.isHotelUnavailable) return null;

    final allCompleted = viewModel.completedCount == viewModel.piscinas.length &&
        viewModel.piscinas.isNotEmpty;

    return FloatingActionButton.extended(
      onPressed: () => _showCheckOut(context, viewModel),
      backgroundColor:
          allCompleted ? GustaguaColors.success : GustaguaColors.primaryCyan,
      // Texto y ícono oscuros: sobre el celeste/verde el color del tema oscuro
      // no llega a 4,5:1.
      foregroundColor: Colors.black,
      icon: const Icon(Icons.logout_rounded),
      label: const Text('Registrar Salida'),
    );
  }

  void _openRequestedCheckOut(PoolsListViewModel viewModel) {
    if (!widget.openCheckOut || _checkOutRequested) return;
    if (viewModel.state != PoolsState.loaded) return;
    _checkOutRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.read<VisitaViewModel>().hasVisitaActiva) return;
      _showCheckOut(context, viewModel);
    });
  }

  /// Muestra el bottom sheet de salida.
  Future<void> _showCheckOut(
    BuildContext context,
    PoolsListViewModel viewModel,
  ) async {
    if (_checkOutOpen) return;
    _checkOutOpen = true;
    try {
      await _runCheckOut(context, viewModel);
    } finally {
      _checkOutOpen = false;
    }
  }

  Future<void> _runCheckOut(
    BuildContext context,
    PoolsListViewModel viewModel,
  ) async {
    // Sin hotel disponible la salida va sola: sus borradores quedan con su
    // aviso y no se borran (mobile#149).
    final unavailable = viewModel.isHotelUnavailable;
    final total = unavailable ? 0 : viewModel.piscinas.length;
    final completed = unavailable ? 0 : viewModel.completedCount;
    final drafts = unavailable ? 0 : viewModel.inProgressCount;
    final pending = total - completed - drafts;

    final result = await CheckOutBottomSheet.show(
      context,
      cuentaNombre: widget.cuentaNombre,
      pendingPools: pending,
      draftsCount: drafts,
      completedCount: completed,
      totalPools: total,
    );

    if (!mounted) return;

    switch (result) {
      case CheckOutResult.cancelled:
        return;
      case CheckOutResult.keepWorking:
        _keepWorking(viewModel);
      case CheckOutResult.registered:
        await _afterCheckOut(
          viewModel,
          keepDrafts: unavailable || viewModel.isHotelUnavailable,
        );
    }
  }

  /// «Seguir con los reportes» (decisión de Cristian, 21/12/2026): vuelve a las
  /// piscinas resaltando las que tienen un borrador sin terminar; si es uno
  /// solo, abre directamente ese. No borra nada.
  void _keepWorking(PoolsListViewModel viewModel) {
    final unfinished = viewModel.inProgressPiscinas;
    if (unfinished.length == 1) {
      setState(() => _highlighted = const <String>{});
      widget.onPiscinaSelected?.call(unfinished.single);
      return;
    }
    setState(() {
      _highlighted = {for (final p in unfinished) p.id.toString()};
    });
  }

  /// La salida quedó registrada. Si había borradores, el piletero ya confirmó
  /// borrarlos en el aviso: recién ahora se borran.
  Future<void> _afterCheckOut(
    PoolsListViewModel viewModel, {
    required bool keepDrafts,
  }) async {
    try {
      if (!keepDrafts) await viewModel.clearAllDrafts();
    } on Object {
      // La salida ya quedó registrada. Si un borrador no se pudo borrar queda
      // en el teléfono (no se pierde nada): no se frena la vuelta al inicio.
    }

    // Salida registrada: mostrar snackbar y volver
    if (!mounted) return;
    showExitRegistered(context);
    // Navegar al home
    Navigator.of(context).pop(true);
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
    if (viewModel.isHotelUnavailable) return _buildUnavailable(context);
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

  /// El hotel se dio de baja con la visita abierta: solo queda registrar la
  /// salida, sin piscinas ni reportes (mobile#149).
  Widget _buildUnavailable(BuildContext context) {
    final viewModel = context.read<PoolsListViewModel>();
    final hasVisit = context.watch<VisitaViewModel>().hasVisitaActiva;
    return ListView(
      padding: const EdgeInsets.all(GustaguaSpacing.md),
      children: [
        const VisitaActiveCard(),
        UnavailableHotelCard(
          nombre: widget.cuentaNombre,
          onRegisterExit: hasVisit
              ? () => _showCheckOut(context, viewModel)
              : null,
        ),
      ],
    );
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

    // Solo cuenta lo que todavía falta terminar: al terminar o descartar un
    // borrador, esa piscina deja de estar resaltada.
    final unfinished = {
      for (final id in _highlighted)
        if (viewModel.isInProgress(id)) id,
    };
    // 1 para la tarjeta de visita activa al inicio y 1 más para el aviso de
    // «te falta terminar» si hay piscinas resaltadas.
    final headerCount = unfinished.isEmpty ? 1 : 2;

    return RefreshIndicator(
      onRefresh: viewModel.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        itemCount: viewModel.piscinas.length + headerCount,
        itemBuilder: (context, index) {
          // Primer item: tarjeta de visita activa
          if (index == 0) {
            return const VisitaActiveCard();
          }
          if (unfinished.isNotEmpty && index == 1) {
            return _UnfinishedBanner(count: unfinished.length);
          }
          final piscina = viewModel.piscinas[index - headerCount];
          final id = piscina.id.toString();
          return PoolCard(
            piscina: piscina,
            state: viewModel.getReportState(id),
            syncGroup: viewModel.syncGroupOfToday(id),
            isHighlighted: unfinished.contains(id),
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

/// Aviso sobre la lista tras «Seguir con los reportes»: cuántos reportes faltan
/// terminar (las piscinas están marcadas más abajo).
class _UnfinishedBanner extends StatelessWidget {
  const _UnfinishedBanner({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.md),
      padding: const EdgeInsets.all(GustaguaSpacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: GustaguaColors.warning, width: 2),
      ),
      child: Row(
        children: [
          const Icon(Icons.edit_note, color: GustaguaColors.warning),
          const SizedBox(width: GustaguaSpacing.sm),
          Expanded(
            child: Text(
              poolsUnfinishedBannerText(count),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// «Te falta terminar 1 reporte» / «Te faltan terminar 3 reportes».
String poolsUnfinishedBannerText(int count) => count == 1
    ? 'Te falta terminar 1 reporte. Está marcado en la lista.'
    : 'Te faltan terminar $count reportes. Están marcados en la lista.';
