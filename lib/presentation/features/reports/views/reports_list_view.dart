import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../viewmodels/reports_list_viewmodel.dart';

/// Vista de lista de reportes.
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
class _ReportsListContent extends StatelessWidget {
  const _ReportsListContent({
    this.onReportSelected,
    this.onNewReport,
  });

  final void Function(Reporte reporte)? onReportSelected;
  final VoidCallback? onNewReport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<ReportsListViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reportes'),
        actions: [
          // Filtro
          PopupMenuButton<EstadoReporte?>(
            icon: Badge(
              isLabelVisible: viewModel.hasActiveFilters,
              child: const Icon(Icons.filter_list),
            ),
            tooltip: 'Filtrar',
            onSelected: viewModel.filterByEstado,
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: null,
                child: Text('Todos'),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: EstadoReporte.borrador,
                child: _buildEstadoItem(theme, EstadoReporte.borrador),
              ),
              PopupMenuItem(
                value: EstadoReporte.enviado,
                child: _buildEstadoItem(theme, EstadoReporte.enviado),
              ),
              PopupMenuItem(
                value: EstadoReporte.observado,
                child: _buildEstadoItem(theme, EstadoReporte.observado),
              ),
              PopupMenuItem(
                value: EstadoReporte.aprobado,
                child: _buildEstadoItem(theme, EstadoReporte.aprobado),
              ),
            ],
          ),
        ],
      ),
      body: _buildBody(context, theme, viewModel),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: onNewReport,
        icon: const Icon(Icons.add),
        label: const Text('Nuevo'),
      ),
    );
  }

  Widget _buildEstadoItem(ThemeData theme, EstadoReporte estado) {
    return Row(
      children: [
        _buildEstadoBadge(theme, estado),
        const SizedBox(width: 8),
        Text(_getEstadoLabel(estado)),
      ],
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
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        itemCount: reportesByDate.length,
        itemBuilder: (context, index) {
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
