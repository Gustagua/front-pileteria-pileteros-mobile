import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';

/// Modal de categorías de filtros estilo legacy
class ReportFilterCategoriesModal extends StatelessWidget {
  const ReportFilterCategoriesModal({
    super.key,
    required this.activeFilters,
    required this.cuentas,
    required this.onFiltersChanged,
    required this.parentContext,
    required this.onShowFilterModal,
  });

  final List<ActiveFilter> activeFilters;
  final List<Cuenta> cuentas;
  final void Function(List<FilterOption> filters, FilterType type)
  onFiltersChanged;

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
                    _buildFilterGroup(
                      context,
                      FilterType.hotel,
                      'Hotel',
                      Icons.hotel_outlined,
                    ),
                    const SizedBox(height: 12),
                    _buildFilterGroup(
                      context,
                      FilterType.piletero,
                      'Piletero',
                      Icons.person_outline,
                    ),
                    const SizedBox(height: 12),
                    _buildFilterGroup(
                      context,
                      FilterType.fecha,
                      'Fecha',
                      Icons.calendar_month_outlined,
                    ),
                    const SizedBox(height: 12),
                    _buildFilterGroup(
                      context,
                      FilterType.estado,
                      'Estado de la pileta',
                      Icons.star_outline,
                    ),
                    const SizedBox(height: 12),
                    _buildFilterGroup(
                      context,
                      FilterType.productos,
                      'Uso de productos',
                      Icons.medical_services_outlined,
                    ),

                    const SizedBox(height: 20),

                    // Sección de Niveles
                    Container(
                      padding: const EdgeInsets.all(16),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: theme.colorScheme.outline.withValues(
                            alpha: 0.2,
                          ),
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
                          _buildFilterGroup(
                            context,
                            FilterType.ph,
                            'pH',
                            Icons.science_outlined,
                          ),
                          const SizedBox(height: 8),
                          _buildFilterGroup(
                            context,
                            FilterType.cloro,
                            'Cloro',
                            Icons.water_drop_outlined,
                          ),
                          const SizedBox(height: 8),
                          _buildFilterGroup(
                            context,
                            FilterType.sal,
                            'Sal',
                            Icons.grain_outlined,
                          ),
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
    final activeCount = activeFilters
        .where((f) => f.option.type == type)
        .length;

    return InkWell(
      onTap: () => onShowFilterModal(type, title),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(
            color: theme.colorScheme.outline.withValues(alpha: 0.2),
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(icon, color: theme.colorScheme.primary, size: 24),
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
class ReportFilterOptionsModal extends StatefulWidget {
  const ReportFilterOptionsModal({
    super.key,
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
  State<ReportFilterOptionsModal> createState() =>
      ReportFilterOptionsModalState();
}

class ReportFilterOptionsModalState extends State<ReportFilterOptionsModal> {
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
                  child: Text(
                    _selectedIds.isEmpty
                        ? 'Cerrar'
                        : 'Aplicar (${_selectedIds.length})',
                  ),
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
