import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../../../../infra/bootstrap/app_initialization_service.dart';
import '../../pools/pools.dart';
import '../../reports/reports.dart';
import '../../settings/settings.dart';
import '../../sync/open_sync_screen.dart';
import '../viewmodels/hotels_list_viewmodel.dart';
import '../../retired/retired_draft_gate.dart';
import 'hotels_list_screen.dart';

/// Vista de lista de hoteles/cuentas: cablea [HotelsListScreen] con la app.
///
/// Al seleccionar una cuenta, navega a PoolsListView.
class HotelsListView extends StatelessWidget {
  const HotelsListView({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => HotelsListViewModel(
        catalogRepository: sl.catalogRepository,
        draftService: sl.draftService,
        ensureCatalogs: appInit.ensureCatalogsForHome,
        catalogSync: () => appInit.catalogSyncFuture,
        openVisit: () => sl.visitaStateCache.visitaActiva,
        catalogSyncStates: sl.syncEngine.stateChanges,
        syncStatus: safeSyncStatus(),
      ),
      child: HotelsListScreen(
        retiredDrafts: sl.retiredDrafts,
        visitaViewModelFor: _visitaViewModel,
        openPools: _openPools,
        openSettings: SettingsView.navigateTo,
      ),
    );
  }

  VisitaViewModel _visitaViewModel(String cuentaId, String cuentaNombre) =>
      VisitaViewModel(
        visitaRepository: sl.visitaRepository,
        visitaStateCache: sl.visitaStateCache,
        syncRequester: sl.syncRequester,
        logger: sl.logger,
        getPileteroId: () => sl.authRepository.currentUserId ?? '',
        cuentaId: cuentaId,
        cuentaNombre: cuentaNombre,
      );

  /// Navega a la pantalla de piscinas con el VisitaViewModel provisto.
  Future<void> _openPools(
    BuildContext context, {
    required String cuentaId,
    required String cuentaNombre,
    required VisitaViewModel visitaViewModel,
    required bool openCheckOut,
  }) async {
    // GlobalKey para acceder al State de PoolsListView
    final poolsKey = GlobalKey<PoolsListViewState>();

    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (routeContext) => MultiProvider(
          providers: [
            ChangeNotifierProvider(
              create: (_) => PoolsListViewModel(
                catalogRepository: sl.catalogRepository,
                draftService: sl.draftService,
                cuentaId: cuentaId,
                syncStatus: safeSyncStatus(),
                isHotelRetired: () =>
                    sl.retiredDrafts?.isHotelRetired(cuentaId) ?? false,
                catalogChanges: sl.retiredDrafts?.changes,
                catalogSyncStates: sl.syncEngine.stateChanges,
              ),
            ),
            ChangeNotifierProvider.value(value: visitaViewModel),
          ],
          child: Builder(
            builder: (poolsContext) => PoolsListView(
              key: poolsKey,
              cuentaNombre: cuentaNombre,
              openCheckOut: openCheckOut,
              onPiscinaSelected: (piscina) async {
                final changed = await _navigateToReportForm(
                  poolsContext,
                  piscina,
                );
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
    );
  }

  Future<bool> _navigateToReportForm(
    BuildContext context,
    Piscina piscina,
  ) async {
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
}
