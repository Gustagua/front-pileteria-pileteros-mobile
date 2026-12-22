import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/reports_list_viewmodel.dart';
import '../widgets/report_card.dart';
import '../widgets/report_filter_button.dart';
import '../widgets/report_sort_button.dart';

/// El contenido de la lista de reportes. Lo que toca el resto de la app (abrir
/// el detalle, Configuración o «Sincronización») entra por parámetros: así la
/// pantalla se prueba sin el localizador de servicios.
class ReportsListScreen extends StatefulWidget {
  const ReportsListScreen({
    super.key,
    required this.openSync,
    required this.openSettings,
    required this.openDetail,
  });

  /// Abre la pantalla «Sincronización».
  final void Function(BuildContext context) openSync;

  /// Abre Configuración.
  final void Function(BuildContext context) openSettings;

  /// Abre el detalle de un reporte que ya está en el servidor.
  final void Function(BuildContext context, Reporte reporte) openDetail;

  @override
  State<ReportsListScreen> createState() => _ReportsListScreenState();
}

class _ReportsListScreenState extends State<ReportsListScreen> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      final viewModel = context.read<ReportsListViewModel>();
      if (!viewModel.isLoadingMore && viewModel.hasMorePages) {
        viewModel.loadMore();
      }
    }
  }

  void _navigateToReportDetail(Reporte reporte) =>
      widget.openDetail(context, reporte);

  void _openSettings(BuildContext context) => widget.openSettings(context);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<ReportsListViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reportes'),
        actions: [
          IconButton(
            tooltip: 'Configuración',
            icon: const Icon(Icons.settings),
            onPressed: () => _openSettings(context),
          ),
        ],
      ),
      body: Column(
        children: [
          const SizedBox(height: 12),
          
          // Barra de ordenamiento y filtros (estilo legacy)
          _buildFilterBar(context, theme, viewModel),
          
          // Mostrar filtros activos como chips
          _buildActiveFiltersBar(context, theme, viewModel),
          
          const SizedBox(height: 8),
          
          // Lista de reportes
          Expanded(
            child: _buildBody(context, theme, viewModel),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8),
      child: Row(
        children: [
          // Botón Ordenar (izquierda) - Estilo legacy
          ReportSortButton(
            currentSort: viewModel.sortOption,
            onSortChanged: viewModel.changeSort,
          ),
          const Spacer(),
          // Botón Filtros (derecha) - Estilo legacy
          ReportFilterButton(
            activeFilters: viewModel.activeFilters,
            cuentas: viewModel.cuentas,
            onFiltersChanged: (filters, type) {
              // Limpiar filtros del tipo actual y agregar los nuevos
              viewModel.clearFiltersOfType(type);
              for (final filter in filters) {
                viewModel.addFilter(filter);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildActiveFiltersBar(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
  ) {
    if (!viewModel.hasActiveFilters) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.filter_list,
                size: 16,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
              const SizedBox(width: 6),
              Text(
                'Filtros aplicados',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                  fontWeight: FontWeight.w500,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: viewModel.clearFilters,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  'Limpiar todo',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: viewModel.activeFilters
                .map((f) => _buildFilterChip(theme, f, viewModel))
                .toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(
    ThemeData theme,
    ActiveFilter filter,
    ReportsListViewModel viewModel,
  ) {
    return FilterChip(
      label: Text(
        filter.option.label,
        style: TextStyle(
          color: theme.colorScheme.onPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      selected: true,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      backgroundColor: theme.colorScheme.primary,
      selectedColor: theme.colorScheme.primary,
      deleteIcon: Icon(
        Icons.close,
        size: 16,
        color: theme.colorScheme.onPrimary,
      ),
      onDeleted: () => viewModel.removeFilter(filter),
      onSelected: (_) {},
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
  ) {
    switch (viewModel.state) {
      case ReportsState.initial:
      case ReportsState.loading:
        return const Center(child: CircularProgressIndicator());

      case ReportsState.noConnection:
        return _withQueued(
          context,
          theme,
          viewModel,
          _buildNoConnection(context, theme, viewModel),
        );

      case ReportsState.error:
        return _withQueued(
          context,
          theme,
          viewModel,
          _buildError(context, theme, viewModel),
        );

      case ReportsState.loaded:
      case ReportsState.loadingMore:
        return _buildList(context, theme, viewModel);
    }
  }

  /// Sin conexión o con un error, lo que está en el teléfono se ve igual: los
  /// reportes pendientes son justo lo que el piletero quiere mirar sin red.
  Widget _withQueued(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
    Widget message,
  ) {
    final queued = viewModel.queuedOnly;
    if (queued.isEmpty) return message;
    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        for (final entry in queued) _buildQueuedCard(context, viewModel, entry),
        // Sin altura fija: a texto grande el aviso crece y la lista scrollea.
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 300),
          child: message,
        ),
      ],
    );
  }

  Widget _buildQueuedCard(
    BuildContext context,
    ReportsListViewModel viewModel,
    QueuedReportEntry entry,
  ) {
    final reporte = entry.reporte;
    return ReportCard(
      key: ValueKey('queued-${entry.group.key}'),
      reporte: reporte,
      hotelNombre: _hotelNombre(viewModel, reporte),
      piscinaNombre:
          reporte.piscinaNombre ?? viewModel.getPiscinaNombre(reporte.piscinaId),
      syncGroup: entry.group,
      isQueued: true,
      // Todavía no tiene detalle en el servidor: se abre lo del envío.
      onTap: () => widget.openSync(context),
    );
  }

  String _hotelNombre(ReportsListViewModel viewModel, Reporte reporte) {
    final cuentaId = viewModel.getCuentaIdForPiscina(reporte.piscinaId);
    return reporte.cuentaNombre ??
        (cuentaId != null
            ? viewModel.getHotelNombre(cuentaId)
            : 'Hotel desconocido');
  }

  Widget _buildNoConnection(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.wifi_off, size: 72, color: theme.colorScheme.error),
            const SizedBox(height: 16),
            Text(
              'Esta funcionalidad requiere conexión a internet',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
              onPressed: viewModel.refresh,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.wifi_off, size: 72, color: theme.colorScheme.error),
            const SizedBox(height: 16),
            Text(
              viewModel.errorMessage ?? 'Error desconocido',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
              onPressed: viewModel.refresh,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
  ) {
    final reportes = viewModel.reportes;
    final queued = viewModel.queuedOnly;

    if (reportes.isEmpty && queued.isEmpty) {
      return _buildEmptyState(theme, viewModel);
    }

    return RefreshIndicator(
      onRefresh: viewModel.refresh,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16.0),
        itemCount:
            queued.length + reportes.length + (viewModel.isLoadingMore ? 1 : 0),
        itemBuilder: (context, index) {
          // Primero lo que solo está en el teléfono, con su estado real.
          if (index < queued.length) {
            return _buildQueuedCard(context, viewModel, queued[index]);
          }
          final serverIndex = index - queued.length;
          if (viewModel.isLoadingMore && serverIndex == reportes.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final reporte = reportes[serverIndex];

          // Preferir datos del JOIN si están disponibles, sino usar lookup del catálogo
          final hotelNombre = _hotelNombre(viewModel, reporte);
          final piscinaNombre = reporte.piscinaNombre ?? 
              viewModel.getPiscinaNombre(reporte.piscinaId);

          return ReportCard(
            reporte: reporte,
            hotelNombre: hotelNombre,
            piscinaNombre: piscinaNombre,
            // Un reporte que ya llegó pero todavía tiene fotos por enviar (o
            // algo que necesita atención) lo dice.
            syncGroup: viewModel.queuedGroupOf(reporte),
            onTap: () => _navigateToReportDetail(reporte),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, ReportsListViewModel viewModel) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.assignment_outlined,
            size: 64,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
          ),
          const SizedBox(height: 16),
          Text(
            'No hay reportes',
            style: theme.textTheme.titleLarge?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Los reportes aparecerán aquí',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          if (viewModel.hasActiveFilters) ...[
            const SizedBox(height: 24),
            AdaptiveButton(
              text: 'Limpiar filtros',
              onPressed: viewModel.clearFilters,
            ),
          ],
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// LEGACY STYLE WIDGETS
// ══════════════════════════════════════════════════════════════════════════════

