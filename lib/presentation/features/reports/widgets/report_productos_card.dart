import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../viewmodels/report_form_viewmodel.dart';

/// Card de productos usados para el formulario de reporte en GPG-Mobile.
///
/// Extiende [ProductosUsadosCard] del UI compartido agregando:
/// - Diálogo para seleccionar producto/marca/cantidad
/// - Capacidad de eliminar productos del borrador
class ReportProductosCard extends StatelessWidget {
  const ReportProductosCard({
    super.key,
    required this.viewModel,
  });

  final ReportFormViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return ProductosUsadosCard(
      productos: viewModel.productosUsados,
      onAdd: () => _showAgregarProductoDialog(context),
      onRemove: viewModel.eliminarProducto,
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
                    onPressed: productoSeleccionado != null &&
                            marcaSeleccionada != null
                        ? () {
                            final cantidad =
                                double.tryParse(cantidadController.text) ?? 1;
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
