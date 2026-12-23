import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../../pools/pools.dart';
import '../../reports/reports.dart';
import '../../settings/settings.dart';
import '../../sync/open_sync_screen.dart';
import '../viewmodels/hotels_list_viewmodel.dart';
import '../widgets/hotel_card.dart';
import '../../retired/retired_draft_gate.dart';
import '../../retired/retired_drafts_section.dart';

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
        draftService: sl.draftService,
        catalogSyncStates: sl.syncEngine.stateChanges,
        syncStatus: safeSyncStatus(),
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
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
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
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => _navigateToSettings(context),
          ),
        ],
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
        return Center(
          child: LoadingIndicator.large(
            message: viewModel.loadingPhase ?? 'Preparando datos...',
          ),
        );

      case HotelsState.error:
        return _buildError(context, theme, viewModel);

      case HotelsState.loaded:
        return Column(
          children: [
            // Lo dado de baja que todavía tiene un borrador (mobile#146).
            RetiredDraftsSection(drafts: sl.retiredDrafts),
            Expanded(child: _buildList(context, theme, viewModel)),
          ],
        );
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
          final inProgressCount = viewModel.inProgressCountByCuenta(cuenta.id);
          final completedCount = viewModel.completedCountByCuenta(cuenta.id);
          final hasActiveSession =
              sl.visitaStateCache.cuentaActivaId == cuenta.id;
          return HotelCard(
            cuenta: cuenta,
            piscinasCount: piscinasCount,
            inProgressCount: inProgressCount,
            completedCount: completedCount,
            needsAttentionCount: viewModel.needsAttentionCountByCuenta(
              cuenta.id,
            ),
            hasActiveSession: hasActiveSession,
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
    // Crear el VisitaViewModel que se usará en check-in y pools
    final visitaVm = VisitaViewModel(
      visitaRepository: sl.visitaRepository,
      visitaStateCache: sl.visitaStateCache,
      syncRequester: sl.syncRequester,
      logger: sl.logger,
      getPileteroId: () => sl.authRepository.currentUserId ?? '',
      cuentaId: cuenta.id,
      cuentaNombre: cuenta.nombre,
    );

    // Verificar si ya hay visita activa para esta cuenta
    if (visitaVm.isVisitaParaEstaCuenta) {
      // Ya tiene entrada registrada, ir directo a piletas
      _pushPoolsScreen(context, viewModel, cuenta, visitaVm);
    } else if (visitaVm.hasVisitaEnOtraCuenta) {
      // Hay visita activa en otra cuenta, mostrar advertencia
      _showOtraCuentaWarning(context, visitaVm);
    } else {
      // No hay visita activa, mostrar check-in
      _showCheckInThenNavigate(context, viewModel, cuenta, visitaVm);
    }
  }

  /// Muestra el bottom sheet de check-in y navega a piletas si se confirma.
  void _showCheckInThenNavigate(
    BuildContext context,
    HotelsListViewModel viewModel,
    Cuenta cuenta,
    VisitaViewModel visitaVm,
  ) async {
    // Mostrar el bottom sheet de check-in directamente desde la pantalla de hoteles
    final checked = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ChangeNotifierProvider.value(
        value: visitaVm,
        child: CheckInBottomSheet(cuentaNombre: cuenta.nombre),
      ),
    );

    if ((checked ?? false) && context.mounted) {
      // Check-in exitoso: navegar a piletas
      _pushPoolsScreen(context, viewModel, cuenta, visitaVm);
    }
  }

  /// Muestra advertencia cuando hay visita activa en otra cuenta.
  void _showOtraCuentaWarning(
    BuildContext context,
    VisitaViewModel visitaVm,
  ) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(
          Icons.warning_amber_rounded,
          color: GustaguaColors.warning,
          size: 48,
        ),
        title: const Text('Visita activa en otro hotel'),
        content: Text(
          'Tienes una entrada registrada en '
          '"${visitaVm.otraCuentaNombre}".\n\n'
          'Debes registrar la salida de ese hotel antes '
          'de ingresar a otro.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  /// Navega a la pantalla de piscinas con el VisitaViewModel provisto.
  void _pushPoolsScreen(
    BuildContext context,
    HotelsListViewModel viewModel,
    Cuenta cuenta,
    VisitaViewModel visitaVm,
  ) {
    // GlobalKey para acceder al State de PoolsListView
    final poolsKey = GlobalKey<PoolsListViewState>();

    Navigator.of(context)
        .push(
      MaterialPageRoute<bool>(
        builder: (routeContext) => MultiProvider(
          providers: [
            ChangeNotifierProvider(
              create: (_) => PoolsListViewModel(
                catalogRepository: sl.catalogRepository,
                draftService: sl.draftService,
                cuentaId: cuenta.id,
                syncStatus: safeSyncStatus(),
              ),
            ),
            ChangeNotifierProvider.value(value: visitaVm),
          ],
          child: Builder(
            builder: (poolsContext) => PoolsListView(
              key: poolsKey,
              cuentaNombre: cuenta.nombre,
              onPiscinaSelected: (piscina) async {
                final changed =
                    await _navigateToReportForm(poolsContext, piscina);
                if (changed && poolsContext.mounted) {
                  // Refrescar la lista de piscinas al volver del formulario
                  await poolsContext.read<PoolsListViewModel>().refresh();
                  // Verificar si todos los reportes están completados
                  poolsKey.currentState?.checkAllReportsCompleted();
                }
              },
            ),
          ),
        ),
      ),
    )
        .then((_) {
      // Al volver de la vista de piscinas, refrescar estados de drafts
      viewModel.refreshDraftStates();
    });
  }

  Future<bool> _navigateToReportForm(
      BuildContext context, Piscina piscina) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => ReportFormViewModel(
            piscinaId: piscina.id.toString(),
            cuentaId: piscina.cuentaId,
            catalogRepository: sl.catalogRepository,
            reportRepository: sl.reportRepository,
            draftService: sl.draftService,
          ),
          child: RetiredDraftGate(
            drafts: sl.retiredDrafts,
            draftService: sl.draftService,
            piscinaId: piscina.id.toString(),
            // El formulario hace pop(true) solo después de enviar.
            child: const ReportFormView(),
          ),
        ),
      ),
    );
    return changed ?? false;
  }

  void _navigateToSettings(BuildContext context) {
    SettingsView.navigateTo(context);
  }
}
