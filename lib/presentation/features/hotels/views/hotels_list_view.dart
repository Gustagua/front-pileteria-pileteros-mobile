import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../../pools/pools.dart';
import '../../reports/reports.dart';
import '../../settings/settings.dart';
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
        draftService: sl.draftService,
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
          final inProgressCount = viewModel.inProgressCountByCuenta(cuenta.id);
          final completedCount = viewModel.completedCountByCuenta(cuenta.id);
          final hasActiveSession =
              sl.visitaStateCache.cuentaActivaId == cuenta.id;
          return _HotelCard(
            cuenta: cuenta,
            piscinasCount: piscinasCount,
            inProgressCount: inProgressCount,
            completedCount: completedCount,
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
      backgroundSyncService: sl.backgroundSync,
      logger: sl.logger,
      pileteroId: sl.authRepository.currentUserId ?? '',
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
          child: const ReportFormView(
              // El callback onSubmitted no es necesario, el formulario
              // hace pop(true) automáticamente después de enviar
              ),
        ),
      ),
    );
    return changed ?? false;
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
            backgroundSyncService: sl.backgroundSync,
          ),
          child: const SettingsView(),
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
    this.inProgressCount = 0,
    this.completedCount = 0,
    this.hasActiveSession = false,
  });

  final Cuenta cuenta;
  final int piscinasCount;
  final int inProgressCount;
  final int completedCount;
  final bool hasActiveSession;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AdaptiveCard(
      margin: const EdgeInsets.only(bottom: 16.0),
      onTap: onTap,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Imagen placeholder del hotel
              ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(12)),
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
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.6),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              cuenta.direccion!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.6),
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
                          color: theme.colorScheme.onSurface
                              .withValues(alpha: 0.7),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$piscinasCount piscina${piscinasCount != 1 ? 's' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.7),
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

          // Badge de estado en esquina superior derecha
          if (inProgressCount > 0 || completedCount > 0 || hasActiveSession)
            Positioned(
              top: 8,
              right: 8,
              child: _buildStatusBadge(context, theme),
            ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(BuildContext context, ThemeData theme) {
    // Si hay en progreso o sesión activa, mostrar lápiz amarillo
    if (inProgressCount > 0 || hasActiveSession) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: GustaguaColors.warning.withValues(alpha: 0.5),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.edit,
              size: 14,
              color: GustaguaColors.warning,
            ),
            if (inProgressCount > 0) ...[
              const SizedBox(width: 4),
              Text(
                '$inProgressCount',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: GustaguaColors.warning,
                ),
              ),
            ],
          ],
        ),
      );
    }

    // Si todos completados, mostrar tilde verde
    if (completedCount == piscinasCount && completedCount > 0) {
      return Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          shape: BoxShape.circle,
          border: Border.all(
            color: GustaguaColors.success.withValues(alpha: 0.5),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: const Icon(
          Icons.check,
          size: 16,
          color: GustaguaColors.success,
        ),
      );
    }

    // Si algunos completados, mostrar progreso
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: GustaguaColors.success.withValues(alpha: 0.5),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.check_circle_outline,
            size: 14,
            color: GustaguaColors.success,
          ),
          const SizedBox(width: 4),
          Text(
            '$completedCount/$piscinasCount',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: GustaguaColors.success,
            ),
          ),
        ],
      ),
    );
  }
}
