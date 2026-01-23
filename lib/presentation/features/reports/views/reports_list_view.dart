import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../viewmodels/reports_list_viewmodel.dart';

/// Vista de lista de reportes con filtros y paginación.
class ReportsListView extends StatelessWidget {
  const ReportsListView({
    super.key,
    this.onReportSelected,
    this.onNewReport,
  });

  final void Function(Reporte reporte)? onReportSelected;
  final VoidCallback? onNewReport;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => ReportsListViewModel(
        reportRepository: sl.reportRepository,
      ),
      child: _ReportsListContent(
        onReportSelected: onReportSelected,
        onNewReport: onNewReport,
      ),
    );
  }
}

/// Contenido interno de la lista de reportes.
class _ReportsListContent extends StatefulWidget {
  const _ReportsListContent({
    this.onReportSelected,
    this.onNewReport,
  });

  final void Function(Reporte reporte)? onReportSelected;
  final VoidCallback? onNewReport;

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<ReportsListViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reportes'),
      ),
      body: Column(
        children: [
          // Barra de filtros y ordenamiento
          _buildFilterBar(context, theme, viewModel),
          
          // Barra de filtros activos
          _buildActiveFiltersBar(context, viewModel),
          
          // Contenido
          Expanded(
            child: _buildBody(context, theme, viewModel),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: widget.onNewReport,
        icon: const Icon(Icons.add),
        label: const Text('Nuevo'),
      ),
    );
  }

  Widget _buildFilterBar(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: GustaguaSpacing.md,
        vertical: GustaguaSpacing.sm,
      ),
      child: Row(
        children: [
          // Botón de filtros
          FilterButton(
            filterGroups: _buildFilterGroups(),
            selectedFilters: _mapActiveFilters(viewModel.activeFilters),
            onFiltersChanged: (filters) => _applyFilters(viewModel, filters),
          ),
          const SizedBox(width: GustaguaSpacing.sm),
          // Botón de ordenamiento
          SortButton<SortOption>(
            currentSort: _mapSortOption(viewModel.sortOption),
            options: _buildSortOptions(),
            onSortChanged: (option) => viewModel.changeSort(option.value),
          ),
        ],
      ),
    );
  }

  List<FilterGroup> _buildFilterGroups() {
    return [
      FilterGroup(
        id: 'estado',
        label: 'Estado del reporte',
        icon: Icons.flag_outlined,
        options: [
          const FilterItem(
            id: 'estado_borrador',
            label: 'Borrador',
            icon: Icons.edit_outlined,
            value: 0,
          ),
          const FilterItem(
            id: 'estado_enviado',
            label: 'Enviado',
            icon: Icons.cloud_done,
            value: 1,
          ),
          const FilterItem(
            id: 'estado_observado',
            label: 'Observado',
            icon: Icons.remove_red_eye,
            value: 2,
          ),
          const FilterItem(
            id: 'estado_aprobado',
            label: 'Aprobado',
            icon: Icons.check_circle,
            value: 3,
          ),
        ],
      ),
      FilterGroup(
        id: 'fecha',
        label: 'Fecha',
        icon: Icons.calendar_today,
        options: [
          const FilterItem(id: 'fecha_hoy', label: 'Hoy', value: 'hoy'),
          const FilterItem(id: 'fecha_ayer', label: 'Ayer', value: 'ayer'),
          const FilterItem(
            id: 'fecha_semana',
            label: 'Últimos 7 días',
            value: 'semana',
          ),
          const FilterItem(
            id: 'fecha_mes',
            label: 'Este mes',
            value: 'mes',
          ),
        ],
      ),
    ];
  }

  List<SelectedFilter> _mapActiveFilters(List<ActiveFilter> filters) {
    return filters.map((f) {
      return SelectedFilter(
        groupId: f.option.type.name,
        item: FilterItem(
          id: f.option.id,
          label: f.option.label,
          value: f.option.value,
        ),
      );
    }).toList();
  }

  void _applyFilters(ReportsListViewModel viewModel, List<SelectedFilter> filters) {
    // Limpiar filtros actuales
    viewModel.clearFilters();
    
    // Aplicar nuevos filtros
    for (final filter in filters) {
      final option = FilterOption(
        id: filter.item.id,
        label: filter.item.label,
        type: _parseFilterType(filter.groupId),
        value: filter.item.value,
        metadata: filter.item.metadata,
      );
      viewModel.addFilter(option);
    }
  }

  FilterType _parseFilterType(String groupId) {
    return FilterType.values.firstWhere(
      (t) => t.name == groupId,
      orElse: () => FilterType.estado,
    );
  }

  List<SortOption<SortOption>> _buildSortOptions() {
    return [
      SortOption<SortOption>(
        value: SortOption.fechaDesc,
        label: 'Fecha (más reciente)',
        shortLabel: 'Fecha',
        icon: Icons.arrow_downward,
        isAscending: false,
      ),
      SortOption<SortOption>(
        value: SortOption.fechaAsc,
        label: 'Fecha (más antigua)',
        shortLabel: 'Fecha',
        icon: Icons.arrow_upward,
        isAscending: true,
      ),
      SortOption<SortOption>(
        value: SortOption.idDesc,
        label: 'ID (mayor a menor)',
        shortLabel: 'ID',
        icon: Icons.arrow_downward,
        isAscending: false,
      ),
      SortOption<SortOption>(
        value: SortOption.idAsc,
        label: 'ID (menor a mayor)',
        shortLabel: 'ID',
        icon: Icons.arrow_upward,
        isAscending: true,
      ),
    ];
  }

  SortOption<SortOption> _mapSortOption(SortOption current) {
    return _buildSortOptions().firstWhere(
      (o) => o.value == current,
      orElse: () => _buildSortOptions().first,
    );
  }

  Widget _buildActiveFiltersBar(
    BuildContext context,
    ReportsListViewModel viewModel,
  ) {
    if (!viewModel.hasActiveFilters) return const SizedBox.shrink();

    return ActiveFiltersBar(
      activeFilters: viewModel.activeFilters
          .map((f) => ActiveFilterItem(
                id: f.option.id,
                label: f.option.label,
                value: f.option.value,
              ))
          .toList(),
      onRemoveFilter: (item) {
        final filter = viewModel.activeFilters.firstWhere(
          (f) => f.option.id == item.id,
        );
        viewModel.removeFilter(filter);
      },
      onClearAll: viewModel.clearFilters,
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

      case ReportsState.error:
        return _buildError(context, theme, viewModel);

      case ReportsState.loaded:
      case ReportsState.loadingMore:
        return _buildList(context, theme, viewModel);
    }
  }

  Widget _buildError(
    BuildContext context,
    ThemeData theme,
    ReportsListViewModel viewModel,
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
              viewModel.errorMessage ?? 'Error desconocido',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: GustaguaSpacing.lg),
            AdaptiveButton(
              text: 'Reintentar',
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
    final reportesByDate = viewModel.reportesByDate;

    if (reportesByDate.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.assignment_outlined,
              size: 64,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              'No hay reportes',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            if (viewModel.hasActiveFilters) ...[
              const SizedBox(height: GustaguaSpacing.sm),
              TextButton(
                onPressed: viewModel.clearFilters,
                child: const Text('Limpiar filtros'),
              ),
            ],
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: viewModel.refresh,
      child: ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        itemCount: reportesByDate.length + (viewModel.isLoadingMore ? 1 : 0),
        itemBuilder: (context, index) {
          // Loading indicator al final
          if (index == reportesByDate.length) {
            return const Padding(
              padding: EdgeInsets.all(GustaguaSpacing.lg),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          
          final date = reportesByDate.keys.elementAt(index);
          final reportes = reportesByDate[date]!;

          return _buildDateSection(context, theme, date, reportes);
        },
      ),
    );
  }

  Widget _buildDateSection(
    BuildContext context,
    ThemeData theme,
    DateTime date,
    List<Reporte> reportes,
  ) {
    final dateFormat = DateFormat('EEEE, d MMMM', 'es');
    final isToday = _isToday(date);
    final isYesterday = _isYesterday(date);

    String dateLabel;
    if (isToday) {
      dateLabel = 'Hoy';
    } else if (isYesterday) {
      dateLabel = 'Ayer';
    } else {
      dateLabel = dateFormat.format(date);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: GustaguaSpacing.sm),
          child: Text(
            dateLabel,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        ...reportes.map((r) => _buildReporteCard(context, theme, r)),
        const SizedBox(height: GustaguaSpacing.sm),
      ],
    );
  }

  Widget _buildReporteCard(
    BuildContext context,
    ThemeData theme,
    Reporte reporte,
  ) {
    final timeFormat = DateFormat('HH:mm');

    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
      child: ListTile(
        leading: _buildEstadoBadge(theme, reporte.estado),
        title: Text('Piscina #${reporte.piscinaId}'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              timeFormat.format(reporte.realizadoEn),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => onReportSelected?.call(reporte),
      ),
    );
  }

  Widget _buildEstadoBadge(ThemeData theme, EstadoReporte estado) {
    final (color, icon) = switch (estado) {
      EstadoReporte.borrador => (Colors.grey, Icons.edit_outlined),
      EstadoReporte.enviado => (Colors.blue, Icons.cloud_done),
      EstadoReporte.observado => (Colors.orange, Icons.remove_red_eye),
      EstadoReporte.aprobado => (Colors.green, Icons.check_circle),
    };

    return CircleAvatar(
      radius: 18,
      backgroundColor: color.withValues(alpha: 0.2),
      child: Icon(icon, color: color, size: 20),
    );
  }

  String _getEstadoLabel(EstadoReporte estado) {
    return switch (estado) {
      EstadoReporte.borrador => 'Borrador',
      EstadoReporte.enviado => 'Enviado',
      EstadoReporte.observado => 'Observado',
      EstadoReporte.aprobado => 'Aprobado',
    };
  }

  bool _isToday(DateTime date) {
    final now = DateTime.now();
    return date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
  }

  bool _isYesterday(DateTime date) {
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    return date.year == yesterday.year &&
        date.month == yesterday.month &&
        date.day == yesterday.day;
  }
}
