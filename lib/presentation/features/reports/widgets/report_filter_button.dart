import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'report_filter_modals.dart';

/// Botón de filtros estilo legacy
class ReportFilterButton extends StatelessWidget {
  const ReportFilterButton({
    super.key,
    required this.activeFilters,
    required this.cuentas,
    required this.onFiltersChanged,
  });

  final List<ActiveFilter> activeFilters;
  final List<Cuenta> cuentas;
  final void Function(List<FilterOption> filters, FilterType type)
  onFiltersChanged;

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
                constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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
      builder: (ctx) => ReportFilterCategoriesModal(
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
      builder: (ctx) => ReportFilterOptionsModal(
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
          const FilterOption(
            id: 'estado_1',
            label: 'Muy malo',
            type: FilterType.estado,
            value: 1,
          ),
          const FilterOption(
            id: 'estado_2',
            label: 'Malo',
            type: FilterType.estado,
            value: 2,
          ),
          const FilterOption(
            id: 'estado_3',
            label: 'Regular',
            type: FilterType.estado,
            value: 3,
          ),
          const FilterOption(
            id: 'estado_4',
            label: 'Bueno',
            type: FilterType.estado,
            value: 4,
          ),
          const FilterOption(
            id: 'estado_5',
            label: 'Excelente',
            type: FilterType.estado,
            value: 5,
          ),
        ];
      case FilterType.fecha:
        return [
          const FilterOption(
            id: 'fecha_hoy',
            label: 'Hoy',
            type: FilterType.fecha,
            value: 'hoy',
          ),
          const FilterOption(
            id: 'fecha_ayer',
            label: 'Ayer',
            type: FilterType.fecha,
            value: 'ayer',
          ),
          const FilterOption(
            id: 'fecha_semana',
            label: 'Últimos 7 días',
            type: FilterType.fecha,
            value: 'semana',
          ),
          const FilterOption(
            id: 'fecha_mes',
            label: 'Este mes',
            type: FilterType.fecha,
            value: 'mes',
          ),
        ];
      case FilterType.ph:
        return [
          const FilterOption(
            id: 'ph_bajo',
            label: 'pH bajo (< 7.0)',
            type: FilterType.ph,
            value: 'menor_7',
          ),
          const FilterOption(
            id: 'ph_alto',
            label: 'pH alto (> 7.8)',
            type: FilterType.ph,
            value: 'mayor_7_8',
          ),
        ];
      case FilterType.cloro:
        return [
          const FilterOption(
            id: 'cloro_bajo',
            label: 'Cloro bajo (< 1.0)',
            type: FilterType.cloro,
            value: 'menor_1',
          ),
          const FilterOption(
            id: 'cloro_alto',
            label: 'Cloro alto (> 3.0)',
            type: FilterType.cloro,
            value: 'mayor_3',
          ),
        ];
      case FilterType.sal:
        return [
          const FilterOption(
            id: 'sal_bajo',
            label: 'Sal bajo (< 3000)',
            type: FilterType.sal,
            value: 'menor_3000',
          ),
          const FilterOption(
            id: 'sal_alto',
            label: 'Sal alto (> 5000)',
            type: FilterType.sal,
            value: 'mayor_5000',
          ),
        ];
      case FilterType.productos:
        return [
          const FilterOption(
            id: 'productos_si',
            label: 'Con productos',
            type: FilterType.productos,
            value: true,
          ),
          const FilterOption(
            id: 'productos_no',
            label: 'Sin productos',
            type: FilterType.productos,
            value: false,
          ),
        ];
      case FilterType.hotel:
        return cuentas
            .map(
              (c) => FilterOption(
                id: 'hotel_${c.id}',
                label: c.nombre,
                type: FilterType.hotel,
                value: c.id,
              ),
            )
            .toList();
      case FilterType.piletero:
        // Por ahora deshabilitado, requiere endpoint de pileteros
        return [];
      case FilterType.revision:
        return [
          const FilterOption(
            id: 'revision_pendiente',
            label: 'Pendiente de revisión',
            type: FilterType.revision,
            value: 'pendiente',
          ),
          const FilterOption(
            id: 'revision_aprobado',
            label: 'Aprobado',
            type: FilterType.revision,
            value: 'aprobado',
          ),
          const FilterOption(
            id: 'revision_rechazado',
            label: 'Rechazado',
            type: FilterType.revision,
            value: 'rechazado',
          ),
        ];
    }
  }
}
