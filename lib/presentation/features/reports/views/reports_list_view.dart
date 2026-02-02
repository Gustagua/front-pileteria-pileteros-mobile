import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../../settings/viewmodels/settings_viewmodel.dart';
import '../../settings/views/settings_view.dart';
import '../viewmodels/reports_list_viewmodel.dart';
import 'report_detail_view.dart';

/// Vista de lista de reportes con filtros y paginación.
///
/// Replica el estilo visual del legacy (GMGustagua).
class ReportsListView extends StatelessWidget {
  const ReportsListView({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => ReportsListViewModel(
        reportRepository: sl.reportRepository,
        catalogRepository: sl.catalogRepository,
      ),
      child: const _ReportsListContent(),
    );
  }
}

class _ReportsListContent extends StatefulWidget {
  const _ReportsListContent();

  @override
  State<_ReportsListContent> createState() => _ReportsListContentState();
}

class _ReportsListContentState extends State<_ReportsListContent> {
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

  void _navigateToReportDetail(Reporte reporte) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReportDetailView(reporte: reporte),
      ),
    );
  }

  void _openSettings(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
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
          _LegacySortButton(
            currentSort: viewModel.sortOption,
            onSortChanged: viewModel.changeSort,
          ),
          const Spacer(),
          // Botón Filtros (derecha) - Estilo legacy
          _LegacyFilterButton(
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
        return _buildNoConnection(context, theme, viewModel);

      case ReportsState.error:
        return _buildError(context, theme, viewModel);

      case ReportsState.loaded:
      case ReportsState.loadingMore:
        return _buildList(context, theme, viewModel);
    }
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

    if (reportes.isEmpty) {
      return _buildEmptyState(theme, viewModel);
    }

    return RefreshIndicator(
      onRefresh: viewModel.refresh,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16.0),
        itemCount: reportes.length + (viewModel.isLoadingMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (viewModel.isLoadingMore && index == reportes.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final reporte = reportes[index];
          
          // Preferir datos del JOIN si están disponibles, sino usar lookup del catálogo
          final hotelNombre = reporte.cuentaNombre ?? 
              (viewModel.getCuentaIdForPiscina(reporte.piscinaId) != null
                  ? viewModel.getHotelNombre(viewModel.getCuentaIdForPiscina(reporte.piscinaId)!)
                  : 'Hotel desconocido');
          final piscinaNombre = reporte.piscinaNombre ?? 
              viewModel.getPiscinaNombre(reporte.piscinaId);
          
          return _ReportCard(
            reporte: reporte,
            hotelNombre: hotelNombre,
            piscinaNombre: piscinaNombre,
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

/// Verifica si un ID de reporte es local (pendiente de subir).
bool _isLocalReportId(dynamic id) {
  return id.toString().startsWith('local_');
}

/// Card de reporte estilo legacy
class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.reporte,
    required this.hotelNombre,
    required this.piscinaNombre,
    required this.onTap,
  });

  final Reporte reporte;
  final String hotelNombre;
  final String piscinaNombre;
  final VoidCallback onTap;

  /// Indica si este reporte es local (pendiente de subir a Supabase).
  bool get isPendingUpload => _isLocalReportId(reporte.id);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isHighContrast = _isHighContrastTheme(theme);

    return Container(
      margin: const EdgeInsets.only(bottom: 16.0),
      child: Material(
        elevation: isHighContrast ? 8.0 : 4.0,
        borderRadius: BorderRadius.circular(12),
        color: isPendingUpload 
            ? theme.cardColor.withValues(alpha: 0.7)
            : theme.cardColor,
        child: InkWell(
          onTap: isPendingUpload ? null : onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(16.0),
            decoration: isHighContrast
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: theme.brightness == Brightness.dark
                          ? Colors.white
                          : Colors.black,
                      width: 2,
                    ),
                  )
                : null,
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.pool,
                          color: isPendingUpload 
                              ? theme.colorScheme.onSurface.withValues(alpha: 0.5)
                              : theme.colorScheme.primary,
                          size: isHighContrast ? 28 : 24,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$hotelNombre - $piscinaNombre',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: isPendingUpload 
                                  ? theme.colorScheme.onSurface.withValues(alpha: 0.6)
                                  : null,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        // Indicador de subida pendiente
                        if (isPendingUpload) ...[
                          _PendingUploadBadge(),
                          const SizedBox(width: 8),
                        ],
                        Text(
                          isPendingUpload ? 'Pendiente' : '#${reporte.id}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: isPendingUpload 
                                ? theme.colorScheme.tertiary
                                : theme.colorScheme.onSurface.withValues(alpha: 0.8),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          Icons.schedule,
                          size: 16,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            _formatDate(reporte.realizadoEn),
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: isHighContrast ? FontWeight.w600 : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // Chips de mediciones (usa MedicionChip de gustagua_ui)
                    // Usa getters del modelo que leen de reporte.mediciones
                    MedicionesChipRow(
                      ph: reporte.ph,
                      cloro: reporte.cloroLibre,
                      sal: reporte.salPpm?.toInt(),
                      temperatura: reporte.temperatura,
                    ),
                    const SizedBox(height: 4),
                  ],
                ),
                // Indicador de revisado (solo si no está pendiente)
                if (reporte.revisorId != null && !isPendingUpload)
                  Positioned(
                    bottom: 4,
                    right: 4,
                    child: Icon(
                      Icons.verified,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  bool _isHighContrastTheme(ThemeData theme) {
    return (theme.brightness == Brightness.light && theme.primaryColor == Colors.black) ||
           (theme.brightness == Brightness.dark && theme.primaryColor == Colors.white);
  }
}

/// Badge animado que indica que el reporte está pendiente de subir.
class _PendingUploadBadge extends StatefulWidget {
  @override
  State<_PendingUploadBadge> createState() => _PendingUploadBadgeState();
}

class _PendingUploadBadgeState extends State<_PendingUploadBadge>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);
    _animation = Tween<double>(begin: 0.4, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Opacity(
          opacity: _animation.value,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.tertiary.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: theme.colorScheme.tertiary.withValues(alpha: 0.5),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.cloud_upload_outlined,
                  size: 14,
                  color: theme.colorScheme.tertiary,
                ),
                const SizedBox(width: 4),
                Text(
                  'Subiendo',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.tertiary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Botón de ordenamiento estilo legacy
class _LegacySortButton extends StatelessWidget {
  const _LegacySortButton({
    required this.currentSort,
    required this.onSortChanged,
  });

  final SortOption currentSort;
  final ValueChanged<SortOption> onSortChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return OutlinedButton.icon(
      icon: Icon(
        Icons.swap_vert,
        size: 18,
        color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
      ),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            currentSort.shortLabel,
            style: TextStyle(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.8),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            currentSort.isAscending ? Icons.arrow_upward : Icons.arrow_downward,
            size: 14,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ],
      ),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: BorderSide(
          color: theme.colorScheme.outline.withValues(alpha: 0.5),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      onPressed: () => _showSortOptions(context),
    );
  }

  void _showSortOptions(BuildContext context) {
    final theme = Theme.of(context);
    
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Ordenar por',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ...SortOption.values.map((option) => _buildSortOption(context, option)),
          ],
        ),
      ),
    );
  }

  Widget _buildSortOption(BuildContext context, SortOption option) {
    final theme = Theme.of(context);
    final isSelected = option == currentSort;

    return InkWell(
      onTap: () {
        onSortChanged(option);
        Navigator.pop(context);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
          children: [
            Icon(
              option.isAscending ? Icons.arrow_upward : Icons.arrow_downward,
              color: isSelected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurface.withValues(alpha: 0.6),
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                option.label,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: isSelected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            if (isSelected)
              Icon(
                Icons.check,
                color: theme.colorScheme.primary,
                size: 20,
              ),
          ],
        ),
      ),
    );
  }
}

/// Botón de filtros estilo legacy
class _LegacyFilterButton extends StatelessWidget {
  const _LegacyFilterButton({
    required this.activeFilters,
    required this.cuentas,
    required this.onFiltersChanged,
  });

  final List<ActiveFilter> activeFilters;
  final List<Cuenta> cuentas;
  final void Function(List<FilterOption> filters, FilterType type) onFiltersChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasFilters = activeFilters.isNotEmpty;

    return OutlinedButton.icon(
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(
            Icons.tune,
            size: 18,
            color: hasFilters
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
          if (hasFilters)
            Positioned(
              right: -6,
              top: -6,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  shape: BoxShape.circle,
                ),
                constraints: const BoxConstraints(
                  minWidth: 14,
                  minHeight: 14,
                ),
                child: Center(
                  child: Text(
                    activeFilters.length.toString(),
                    style: TextStyle(
                      color: theme.colorScheme.onPrimary,
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      label: Text(
        'Filtros',
        style: TextStyle(
          color: hasFilters
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurface.withValues(alpha: 0.8),
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: BorderSide(
          color: hasFilters
              ? theme.colorScheme.primary
              : theme.colorScheme.outline.withValues(alpha: 0.5),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      onPressed: () => _showFilterOptions(context),
    );
  }

  void _showFilterOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _FilterCategoriesModal(
        activeFilters: activeFilters,
        cuentas: cuentas,
        onFiltersChanged: onFiltersChanged,
        // Pasar contexto padre para navegación entre modales
        parentContext: context,
        onShowFilterModal: (type, title) {
          Navigator.of(ctx).pop();
          Future.microtask(() {
            if (context.mounted) {
              _showFilterModal(context, type, title);
            }
          });
        },
      ),
    );
  }

  void _showFilterModal(BuildContext context, FilterType type, String title) {
    final options = _getFilterOptions(type);
    
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _FilterOptionsModal(
        type: type,
        title: title,
        options: options,
        selectedIds: activeFilters
            .where((f) => f.option.type == type)
            .map((f) => f.option.id)
            .toSet(),
        onApply: (selectedOptions) {
          onFiltersChanged(selectedOptions, type);
        },
        onBack: () {
          Navigator.of(ctx).pop();
          Future.microtask(() {
            if (context.mounted) {
              _showFilterOptions(context);
            }
          });
        },
      ),
    );
  }

  List<FilterOption> _getFilterOptions(FilterType type) {
    switch (type) {
      case FilterType.estado:
        return [
          const FilterOption(id: 'estado_1', label: 'Muy malo', type: FilterType.estado, value: 1),
          const FilterOption(id: 'estado_2', label: 'Malo', type: FilterType.estado, value: 2),
          const FilterOption(id: 'estado_3', label: 'Regular', type: FilterType.estado, value: 3),
          const FilterOption(id: 'estado_4', label: 'Bueno', type: FilterType.estado, value: 4),
          const FilterOption(id: 'estado_5', label: 'Excelente', type: FilterType.estado, value: 5),
        ];
      case FilterType.fecha:
        return [
          const FilterOption(id: 'fecha_hoy', label: 'Hoy', type: FilterType.fecha, value: 'hoy'),
          const FilterOption(id: 'fecha_ayer', label: 'Ayer', type: FilterType.fecha, value: 'ayer'),
          const FilterOption(id: 'fecha_semana', label: 'Últimos 7 días', type: FilterType.fecha, value: 'semana'),
          const FilterOption(id: 'fecha_mes', label: 'Este mes', type: FilterType.fecha, value: 'mes'),
        ];
      case FilterType.ph:
        return [
          const FilterOption(id: 'ph_bajo', label: 'pH bajo (< 7.0)', type: FilterType.ph, value: 'menor_7'),
          const FilterOption(id: 'ph_alto', label: 'pH alto (> 7.8)', type: FilterType.ph, value: 'mayor_7_8'),
        ];
      case FilterType.cloro:
        return [
          const FilterOption(id: 'cloro_bajo', label: 'Cloro bajo (< 1.0)', type: FilterType.cloro, value: 'menor_1'),
          const FilterOption(id: 'cloro_alto', label: 'Cloro alto (> 3.0)', type: FilterType.cloro, value: 'mayor_3'),
        ];
      case FilterType.sal:
        return [
          const FilterOption(id: 'sal_bajo', label: 'Sal bajo (< 3000)', type: FilterType.sal, value: 'menor_3000'),
          const FilterOption(id: 'sal_alto', label: 'Sal alto (> 5000)', type: FilterType.sal, value: 'mayor_5000'),
        ];
      case FilterType.productos:
        return [
          const FilterOption(id: 'productos_si', label: 'Con productos', type: FilterType.productos, value: true),
          const FilterOption(id: 'productos_no', label: 'Sin productos', type: FilterType.productos, value: false),
        ];
      case FilterType.hotel:
        return cuentas.map((c) => FilterOption(
          id: 'hotel_${c.id}',
          label: c.nombre,
          type: FilterType.hotel,
          value: c.id,
        )).toList();
      case FilterType.piletero:
        // Por ahora deshabilitado, requiere endpoint de pileteros
        return [];
      case FilterType.revision:
        return [
          const FilterOption(id: 'revision_pendiente', label: 'Pendiente de revisión', type: FilterType.revision, value: 'pendiente'),
          const FilterOption(id: 'revision_aprobado', label: 'Aprobado', type: FilterType.revision, value: 'aprobado'),
          const FilterOption(id: 'revision_rechazado', label: 'Rechazado', type: FilterType.revision, value: 'rechazado'),
        ];
    }
  }
}

/// Modal de categorías de filtros estilo legacy
class _FilterCategoriesModal extends StatelessWidget {
  const _FilterCategoriesModal({
    required this.activeFilters,
    required this.cuentas,
    required this.onFiltersChanged,
    required this.parentContext,
    required this.onShowFilterModal,
  });

  final List<ActiveFilter> activeFilters;
  final List<Cuenta> cuentas;
  final void Function(List<FilterOption> filters, FilterType type) onFiltersChanged;
  /// Contexto padre para poder navegar correctamente entre modales
  final BuildContext parentContext;
  /// Callback para mostrar el modal de opciones de filtro
  final void Function(FilterType type, String title) onShowFilterModal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.7,
      ),
      child: DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.3,
        maxChildSize: 0.9,
        builder: (context, scrollController) => Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              // Drag handle
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    Text(
                      'Filtrar reportes',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 20),
                    
                    // Grupos de filtros en orden del legacy
                    _buildFilterGroup(context, FilterType.hotel, 'Hotel', Icons.hotel_outlined),
                    const SizedBox(height: 12),
                    _buildFilterGroup(context, FilterType.piletero, 'Piletero', Icons.person_outline),
                    const SizedBox(height: 12),
                    _buildFilterGroup(context, FilterType.fecha, 'Fecha', Icons.calendar_month_outlined),
                    const SizedBox(height: 12),
                    _buildFilterGroup(context, FilterType.estado, 'Estado de la pileta', Icons.star_outline),
                    const SizedBox(height: 12),
                    _buildFilterGroup(context, FilterType.productos, 'Uso de productos', Icons.medical_services_outlined),
                    
                    const SizedBox(height: 20),
                    
                    // Sección de Niveles
                    Container(
                      padding: const EdgeInsets.all(16),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: theme.colorScheme.outline.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.tune,
                                color: theme.colorScheme.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Niveles',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          _buildFilterGroup(context, FilterType.ph, 'pH', Icons.science_outlined),
                          const SizedBox(height: 8),
                          _buildFilterGroup(context, FilterType.cloro, 'Cloro', Icons.water_drop_outlined),
                          const SizedBox(height: 8),
                          _buildFilterGroup(context, FilterType.sal, 'Sal', Icons.grain_outlined),
                        ],
                      ),
                    ),
                    
                    const SizedBox(height: 100),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterGroup(
    BuildContext context,
    FilterType type,
    String title,
    IconData icon,
  ) {
    final theme = Theme.of(context);
    final activeCount = activeFilters.where((f) => f.option.type == type).length;

    return InkWell(
      onTap: () => onShowFilterModal(type, title),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outline.withValues(alpha: 0.2)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: theme.colorScheme.primary,
              size: 24,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (activeCount > 0) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  activeCount.toString(),
                  style: TextStyle(
                    color: theme.colorScheme.onPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Icon(
              Icons.chevron_right,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// Modal de opciones de filtro
class _FilterOptionsModal extends StatefulWidget {
  const _FilterOptionsModal({
    required this.type,
    required this.title,
    required this.options,
    required this.selectedIds,
    required this.onApply,
    required this.onBack,
  });

  final FilterType type;
  final String title;
  final List<FilterOption> options;
  final Set<String> selectedIds;
  final void Function(List<FilterOption> selected) onApply;
  final VoidCallback onBack;

  @override
  State<_FilterOptionsModal> createState() => _FilterOptionsModalState();
}

class _FilterOptionsModalState extends State<_FilterOptionsModal> {
  late Set<String> _selectedIds;

  @override
  void initState() {
    super.initState();
    _selectedIds = Set.from(widget.selectedIds);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              IconButton(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Volver a categorías',
              ),
              Expanded(
                child: Text(
                  widget.title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Opciones
          ...widget.options.map((option) => _buildOptionTile(option, theme)),

          const SizedBox(height: 20),

          // Botones
          Row(
            children: [
              if (_selectedIds.isNotEmpty) ...[
                Expanded(
                  child: TextButton(
                    onPressed: () => setState(() => _selectedIds.clear()),
                    child: const Text('Limpiar'),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: ElevatedButton(
                  onPressed: () {
                    final selected = widget.options
                        .where((o) => _selectedIds.contains(o.id))
                        .toList();
                    widget.onApply(selected);
                    Navigator.pop(context);
                  },
                  child: Text(_selectedIds.isEmpty
                      ? 'Cerrar'
                      : 'Aplicar (${_selectedIds.length})'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOptionTile(FilterOption option, ThemeData theme) {
    final isSelected = _selectedIds.contains(option.id);

    return InkWell(
      onTap: () {
        setState(() {
          if (isSelected) {
            _selectedIds.remove(option.id);
          } else {
            // Para estado, permitir solo una selección
            if (widget.type == FilterType.estado) {
              _selectedIds.clear();
            }
            _selectedIds.add(option.id);
          }
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                option.label,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: isSelected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            if (isSelected)
              Icon(
                Icons.check_circle,
                color: theme.colorScheme.primary,
                size: 22,
              )
            else
              Icon(
                Icons.circle_outlined,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
                size: 22,
              ),
          ],
        ),
      ),
    );
  }
}
