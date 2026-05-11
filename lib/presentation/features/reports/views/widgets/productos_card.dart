import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../viewmodels/report_form_viewmodel.dart';

/// Card para gestionar productos usados en el reporte.
class ProductosCard extends StatelessWidget {
  const ProductosCard({
    super.key,
    required this.viewModel,
  });

  final ReportFormViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.inventory_2, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Productos Usados',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),
            OutlinedButton.icon(
              onPressed: () => _showAgregarProductoDialog(context),
              icon: const Icon(Icons.add),
              label: const Text('Agregar Producto'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
            ),
            if (viewModel.productosUsados.isNotEmpty) ...[
              const SizedBox(height: GustaguaSpacing.md),
              Text(
                'Productos Agregados:',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: GustaguaSpacing.sm),
              ...viewModel.productosUsados.asMap().entries.map((entry) {
                final index = entry.key;
                final producto = entry.value;
                return _ProductoItem(
                  producto: producto,
                  unidad: _getUnidadByItem(producto.producto),
                  onDelete: () => viewModel.eliminarProducto(index),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showAgregarProductoDialog(BuildContext context) async {
    if (viewModel.productos.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay productos disponibles')),
      );
      return;
    }

    Item? productoSeleccionado;
    final cantidadController = TextEditingController(text: '1');

    final marcaPorDefecto = viewModel.marcas.isNotEmpty
        ? viewModel.marcas.firstWhere(
            (m) => m.id == 1 || m.nombre.toLowerCase() == 'sin marca',
            orElse: () => viewModel.marcas.first,
          )
        : null;

    if (marcaPorDefecto == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay marcas disponibles')),
      );
      return;
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
            left: GustaguaSpacing.md,
            right: GustaguaSpacing.md,
            top: GustaguaSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Agregar Producto',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: GustaguaSpacing.md),
              DropdownButtonFormField<Item>(
                decoration: const InputDecoration(
                  labelText: 'Producto',
                  border: OutlineInputBorder(),
                ),
                value: productoSeleccionado,
                hint: const Text('Seleccione un producto'),
                items: viewModel.productos
                    .map(
                      (p) => DropdownMenuItem(
                        value: p,
                        child: Text(p.nombre),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  setState(() {
                    productoSeleccionado = value;
                  });
                },
              ),
              const SizedBox(height: GustaguaSpacing.md),
              TextFormField(
                controller: cantidadController,
                decoration: InputDecoration(
                  labelText:
                      'Cantidad${_unidadLabel(productoSeleccionado) != null ? ' (${_unidadLabel(productoSeleccionado)})' : ''}',
                  border: const OutlineInputBorder(),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}')),
                ],
              ),
              const SizedBox(height: GustaguaSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: GustaguaSpacing.sm),
                  FilledButton(
                    onPressed: productoSeleccionado != null
                        ? () {
                            final cantidad =
                                double.tryParse(cantidadController.text) ?? 1;
                            if (cantidad > 0) {
                              viewModel.agregarProducto(
                                productoSeleccionado!,
                                marcaPorDefecto,
                                cantidad,
                              );
                              Navigator.pop(context);
                            }
                          }
                        : null,
                    child: const Text('Agregar'),
                  ),
                ],
              ),
              const SizedBox(height: GustaguaSpacing.md),
            ],
          ),
        ),
      ),
    );
  }

  UnidadMedida? _getUnidadByItem(Item item) {
    final unidadId = item.unidadMedidaId;
    if (unidadId == null) return null;
    return viewModel.getUnidadById(unidadId);
  }

  String? _unidadLabel(Item? item) {
    if (item == null) return null;
    return _getUnidadByItem(item)?.abreviatura;
  }
}

class _ProductoItem extends StatelessWidget {
  const _ProductoItem({
    required this.producto,
    required this.unidad,
    required this.onDelete,
  });

  final ProductoUsado producto;
  final UnidadMedida? unidad;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
      child: ListTile(
        title: Text(
          producto.producto.nombre,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          'Cantidad: ${producto.cantidad.toStringAsFixed(1)}${unidad != null ? ' ${unidad!.abreviatura}' : ''}',
          style: theme.textTheme.bodySmall,
        ),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline, color: Colors.red),
          onPressed: onDelete,
        ),
      ),
    );
  }
}
