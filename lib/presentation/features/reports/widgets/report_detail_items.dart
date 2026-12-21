// Listas de la vista de detalle de un reporte: tareas y productos usados.

import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';

/// Tareas realizadas; los nombres se resuelven con el catálogo local.
class ReportDetailTareasCard extends StatelessWidget {
  const ReportDetailTareasCard({
    super.key,
    required this.reporte,
    required this.tareasMap,
  });

  final Reporte reporte;
  final Map<int, Tarea> tareasMap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tareas = reporte.tareas ?? [];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.checklist,
                  color: theme.colorScheme.primary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  'Tareas realizadas',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${tareas.length}',
                    style: TextStyle(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...tareas.map((tarea) => _buildTareaRow(theme, tarea, tareasMap)),
          ],
        ),
      ),
    );
  }
}

/// Productos usados, con el botón para agregar uno si el permiso lo habilita.
class ReportDetailProductosCard extends StatelessWidget {
  const ReportDetailProductosCard({
    super.key,
    required this.reporte,
    required this.itemsMap,
    required this.marcasMap,
    required this.unidadesMap,
    required this.canAdd,
    required this.hoursLeft,
    required this.isCheckingPermission,
    required this.isAddingProduct,
    required this.onAddProduct,
  });

  final Reporte reporte;
  final Map<int, Item> itemsMap;
  final Map<int, Marca> marcasMap;
  final Map<int, UnidadMedida> unidadesMap;

  /// Si el piletero puede agregar productos a este reporte todavía.
  final bool canAdd;

  /// Horas que quedan para agregar productos (si el servidor las informó).
  final double? hoursLeft;

  final bool isCheckingPermission;
  final bool isAddingProduct;
  final VoidCallback onAddProduct;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = reporte.items ?? [];
    final hoursLeft = this.hoursLeft;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.inventory_2,
                  color: theme.colorScheme.primary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Productos utilizados',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                // Botón para agregar producto (si tiene permiso)
                if (canAdd && !isCheckingPermission)
                  TextButton.icon(
                    onPressed: isAddingProduct ? null : onAddProduct,
                    icon: isAddingProduct
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add, size: 18),
                    label: const Text('Agregar'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                if (isCheckingPermission)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            // Info de tiempo restante
            if (canAdd && hoursLeft != null && hoursLeft > 0) ...[
              const SizedBox(height: 4),
              Text(
                'Puedes agregar productos por ${hoursLeft.toStringAsFixed(1)}h más',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (items.isEmpty)
              Text(
                'No se registraron productos',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  fontStyle: FontStyle.italic,
                ),
              )
            else
              ...items.map(
                (item) => _buildProductoRow(
                  theme,
                  item,
                  itemsMap,
                  marcasMap,
                  unidadesMap,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Widget _buildTareaRow(
  ThemeData theme,
  ReporteTarea tarea,
  Map<int, Tarea> tareasMap,
) {
  // Resolver nombre de la tarea desde el catálogo local
  final tareaInfo = tareasMap[tarea.tareaId];
  final nombre = tareaInfo?.nombre ?? 'Tarea #${tarea.tareaId}';
  final descripcion = tareaInfo?.descripcion;

  return Container(
    padding: const EdgeInsets.symmetric(vertical: 8),
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.5)),
      ),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.check_circle, color: Colors.green, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                nombre,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (descripcion != null)
                Text(
                  descripcion,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _buildProductoRow(
  ThemeData theme,
  ReporteItem item,
  Map<int, Item> itemsMap,
  Map<int, Marca> marcasMap,
  Map<int, UnidadMedida> unidadesMap,
) {
  // Resolver nombres: preferir snapshot, fallback a catálogo local
  final itemInfo = itemsMap[item.itemId];
  final nombre =
      item.nombreSnapshot ?? itemInfo?.nombre ?? 'Producto #${item.itemId}';
  final marca =
      item.marcaSnapshot ??
      (itemInfo?.marcaId != null ? marcasMap[itemInfo!.marcaId]?.nombre : null);
  final unidad = itemInfo?.unidadMedidaId != null
      ? unidadesMap[itemInfo!.unidadMedidaId!]?.abreviatura
      : null;

  return Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.5)),
      ),
    ),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(Icons.science, size: 18),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                nombre,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (marca != null)
                Text(
                  marca,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
            ],
          ),
        ),
        if (item.cantidadUsada != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${item.cantidadUsada!.toStringAsFixed(item.cantidadUsada! % 1 == 0 ? 0 : 1)}${unidad != null ? ' $unidad' : ''}',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
      ],
    ),
  );
}
