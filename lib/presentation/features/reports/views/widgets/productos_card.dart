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

            // Botón para agregar producto
            OutlinedButton.icon(
              onPressed: () => _showAgregarProductoDialog(context),
              icon: const Icon(Icons.add),
              label: const Text('Agregar Producto'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
            ),

            // Lista de productos agregados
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
    Marca? marcaSeleccionada;
    final cantidadController = TextEditingController(text: '1');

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

              // Selector de producto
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

              // Selector de marca
              DropdownButtonFormField<Marca>(
                decoration: const InputDecoration(
                  labelText: 'Marca',
                  border: OutlineInputBorder(),
                ),
                value: marcaSeleccionada,
                hint: const Text('Seleccione una marca'),
                items: viewModel.marcas
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        child: Text(m.nombre),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  setState(() {
                    marcaSeleccionada = value;
                  });
                },
              ),
              const SizedBox(height: GustaguaSpacing.md),

              // Campo de cantidad
              TextFormField(
                controller: cantidadController,
                decoration: const InputDecoration(
                  labelText: 'Cantidad',
                  border: OutlineInputBorder(),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}')),
                ],
              ),
              const SizedBox(height: GustaguaSpacing.lg),

              // Botones
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: GustaguaSpacing.sm),
                  FilledButton(
                    onPressed:
                        productoSeleccionado != null && marcaSeleccionada != null
                            ? () {
                                final cantidad =
                                    double.tryParse(cantidadController.text) ??
                                        1;
                                if (cantidad > 0) {
                                  viewModel.agregarProducto(
                                    productoSeleccionado!,
                                    marcaSeleccionada!,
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
}

class _ProductoItem extends StatelessWidget {
  const _ProductoItem({
    required this.producto,
    required this.onDelete,
  });

  final ProductoUsado producto;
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
          'Marca: ${producto.marca.nombre} | Cantidad: ${producto.cantidad.toStringAsFixed(1)}',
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
