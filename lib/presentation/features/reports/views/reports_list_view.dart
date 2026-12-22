import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../../settings/views/settings_view.dart';
import '../../sync/open_sync_screen.dart';
import '../viewmodels/reports_list_viewmodel.dart';
import 'report_detail_view.dart';
import 'reports_list_screen.dart';

/// Vista de lista de reportes con filtros y paginación.
///
/// Replica el estilo visual del legacy (GMGustagua). Arma el ViewModel con los
/// servicios de la app; el contenido está en [ReportsListScreen].
class ReportsListView extends StatelessWidget {
  const ReportsListView({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => ReportsListViewModel(
        reportRepository: sl.reportRepository,
        catalogRepository: sl.catalogRepository,
        // El estado real de lo que todavía no llegó (SYNC-32): sin el motor
        // arrancado, la lista muestra solo lo del servidor.
        syncStatus: safeSyncStatus(),
      ),
      child: ReportsListScreen(
        openSync: openSyncScreen,
        openSettings: SettingsView.navigateTo,
        openDetail: (context, Reporte reporte) {
          Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => ReportDetailView(reporte: reporte),
            ),
          );
        },
      ),
    );
  }
}
