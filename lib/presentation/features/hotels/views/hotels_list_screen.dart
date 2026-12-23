import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../data/services/retired_drafts.dart';
import '../../../../infra/cache/visita_state_cache.dart';
import '../../pools/viewmodels/visita_viewmodel.dart';
import '../../pools/views/check_in_bottom_sheet.dart';
import '../../pools/views/check_out_bottom_sheet.dart';
import '../../retired/retired_drafts_section.dart';
import '../../retired/unavailable_hotel_card.dart';
import '../viewmodels/hotels_list_viewmodel.dart';
import '../widgets/hotel_card.dart';

/// Arma el `VisitaViewModel` de un hotel.
typedef VisitaViewModelFactory =
    VisitaViewModel Function(String cuentaId, String cuentaNombre);

/// Abre las piscinas de un hotel; termina al volver. Con [openCheckOut] abre
/// además el aviso de salida.
typedef PoolsOpener =
    Future<void> Function(
      BuildContext context, {
      required String cuentaId,
      required String cuentaNombre,
      required VisitaViewModel visitaViewModel,
      required bool openCheckOut,
    });

/// La lista de hoteles. No toca la app: lo que necesita de ella llega por
/// parámetros (`HotelsListView` lo cablea), así se prueba sola.
class HotelsListScreen extends StatefulWidget {
  const HotelsListScreen({
    super.key,
    required this.retiredDrafts,
    required this.visitaViewModelFor,
    required this.openPools,
    required this.openSettings,
  });

  final RetiredDrafts? retiredDrafts;
  final VisitaViewModelFactory visitaViewModelFor;
  final PoolsOpener openPools;
  final void Function(BuildContext context) openSettings;

  @override
  State<HotelsListScreen> createState() => _HotelsListScreenState();
}

class _HotelsListScreenState extends State<HotelsListScreen> {
  /// Un hotel se está abriendo (o la salida se está registrando): un segundo
  /// toque no abre otra cosa encima.
  bool _isOpening = false;

  HotelsListViewModel get _viewModel => context.read<HotelsListViewModel>();

  Future<void> _guard(Future<void> Function() action) async {
    if (_isOpening) return;
    _isOpening = true;
    try {
      await action();
    } finally {
      _isOpening = false;
    }
  }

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
            Icon(Icons.hotel, color: theme.appBarTheme.foregroundColor),
            const SizedBox(width: 8),
            const Text('Hoteles'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => widget.openSettings(context),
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
            RetiredDraftsSection(drafts: widget.retiredDrafts),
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
            Icon(Icons.error_outline, size: 64, color: theme.colorScheme.error),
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
    final unavailable = viewModel.unavailableVisit;

    if (cuentas.isEmpty && unavailable == null) {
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

    // El hotel de la visita que ya no está va primero: es lo que hay que cerrar.
    final extra = unavailable == null ? 0 : 1;
    final activeCuentaId = viewModel.openVisit?.cuentaId;

    return RefreshIndicator(
      onRefresh: viewModel.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.all(16.0),
        itemCount: cuentas.length + extra,
        itemBuilder: (context, index) {
          if (unavailable != null && index == 0) {
            return UnavailableHotelCard(
              nombre: unavailable.cuentaNombre,
              onRegisterExit: () =>
                  _guard(() => _registerUnavailableExit(unavailable)),
            );
          }
          final cuenta = cuentas[index - extra];
          return HotelCard(
            cuenta: cuenta,
            piscinasCount: viewModel.piscinaCountByCuenta(cuenta.id),
            inProgressCount: viewModel.inProgressCountByCuenta(cuenta.id),
            completedCount: viewModel.completedCountByCuenta(cuenta.id),
            needsAttentionCount: viewModel.needsAttentionCountByCuenta(
              cuenta.id,
            ),
            hasActiveSession: activeCuentaId == cuenta.id,
            onTap: () => _guard(() => _openHotel(cuenta)),
          );
        },
      ),
    );
  }

  Future<void> _openHotel(Cuenta cuenta) async {
    // El VisitaViewModel que usan el check-in y las piscinas.
    final visitaVm = widget.visitaViewModelFor(cuenta.id, cuenta.nombre);

    if (visitaVm.isVisitaParaEstaCuenta) {
      // Ya tiene entrada registrada, ir directo a piletas
      await _openPools(cuenta.id, cuenta.nombre, visitaVm);
    } else if (visitaVm.hasVisitaEnOtraCuenta) {
      // Hay visita activa en otra cuenta, mostrar advertencia
      final goToExit = await _warnOtherVisit(visitaVm);
      if (goToExit && mounted) await _registerOtherExit();
    } else if (await _checkIn(cuenta, visitaVm) && mounted) {
      await _openPools(cuenta.id, cuenta.nombre, visitaVm);
    }
  }

  /// El bottom sheet de entrada, desde esta pantalla. `true` si se registró.
  Future<bool> _checkIn(Cuenta cuenta, VisitaViewModel visitaVm) async {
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
    return checked ?? false;
  }

  /// Aviso de visita abierta en otro hotel. `true` si el piletero quiere
  /// registrar esa salida.
  Future<bool> _warnOtherVisit(VisitaViewModel visitaVm) async {
    final goToExit = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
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
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Entendido'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(kRegisterExit),
          ),
        ],
      ),
    );
    return goToExit ?? false;
  }

  /// Lleva a registrar la salida del hotel de la visita abierta.
  Future<void> _registerOtherExit() async {
    final visit = _viewModel.openVisit;
    if (visit == null) return;
    final cuenta = _viewModel.getCuentaById(visit.cuentaId);
    if (cuenta == null) {
      await _registerUnavailableExit(visit);
      return;
    }
    // Con el hotel disponible, la salida de siempre: desde sus piscinas, con el
    // aviso de pendientes y borradores.
    await _openPools(
      cuenta.id,
      cuenta.nombre,
      widget.visitaViewModelFor(cuenta.id, cuenta.nombre),
      openCheckOut: true,
    );
  }

  /// La salida de un hotel que ya no está disponible: solo la hora y confirmar.
  /// No toca los borradores (mobile#149).
  Future<void> _registerUnavailableExit(VisitaActiva visit) async {
    final viewModel = _viewModel;
    final result = await CheckOutBottomSheet.show(
      context,
      visitaViewModel: widget.visitaViewModelFor(
        visit.cuentaId,
        visit.cuentaNombre,
      ),
      cuentaNombre: visit.cuentaNombre,
      pendingPools: 0,
      draftsCount: 0,
      completedCount: 0,
      totalPools: 0,
    );
    if (!mounted) return;
    if (result == CheckOutResult.registered) showExitRegistered(context);
    await viewModel.refreshFromLocal();
  }

  Future<void> _openPools(
    String cuentaId,
    String cuentaNombre,
    VisitaViewModel visitaVm, {
    bool openCheckOut = false,
  }) async {
    final viewModel = _viewModel;
    await widget.openPools(
      context,
      cuentaId: cuentaId,
      cuentaNombre: cuentaNombre,
      visitaViewModel: visitaVm,
      openCheckOut: openCheckOut,
    );
    if (!mounted) return;
    // Al volver: los borradores, y la visita pudo cerrarse.
    viewModel.refreshDraftStates();
    unawaited(viewModel.refreshFromLocal());
  }
}
