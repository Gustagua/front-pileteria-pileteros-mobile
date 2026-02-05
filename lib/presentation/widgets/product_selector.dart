import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

/// Resultado de selección de producto.
class ProductSelection {
  const ProductSelection({
    required this.item,
    required this.marca,
    required this.cantidad,
  });

  final Item item;
  final Marca marca;
  final double cantidad;

  /// Nombre del producto (snapshot).
  String get nombreSnapshot => item.nombre;

  /// Nombre de la marca (snapshot).
  String get marcaSnapshot => marca.nombre;
}

/// Muestra un bottom sheet para seleccionar un producto con marca y cantidad.
///
/// Retorna `null` si se cancela, o [ProductSelection] si se confirma.
///
/// Ejemplo:
/// ```dart
/// final result = await showProductSelector(
///   context: context,
///   productos: viewModel.productos,
///   marcas: viewModel.marcas,
///   title: 'Agregar Producto',
/// );
/// if (result != null) {
///   // Hacer algo con result.item, result.marca, result.cantidad
/// }
/// ```
Future<ProductSelection?> showProductSelector({
  required BuildContext context,
  required List<Item> productos,
  required List<Marca> marcas,
  String title = 'Agregar Producto',
  String confirmLabel = 'Agregar',
  double defaultCantidad = 1,
}) {
  return showModalBottomSheet<ProductSelection>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _ProductSelectorSheet(
      productos: productos,
      marcas: marcas,
      title: title,
      confirmLabel: confirmLabel,
      defaultCantidad: defaultCantidad,
    ),
  );
}

class _ProductSelectorSheet extends StatefulWidget {
  const _ProductSelectorSheet({
    required this.productos,
    required this.marcas,
    required this.title,
    required this.confirmLabel,
    required this.defaultCantidad,
  });

  final List<Item> productos;
  final List<Marca> marcas;
  final String title;
  final String confirmLabel;
  final double defaultCantidad;

  @override
  State<_ProductSelectorSheet> createState() => _ProductSelectorSheetState();
}

class _ProductSelectorSheetState extends State<_ProductSelectorSheet> {
  Item? _productoSeleccionado;
  Marca? _marcaSeleccionada;
  late TextEditingController _cantidadController;

  @override
  void initState() {
    super.initState();
    _cantidadController = TextEditingController(
      text: widget.defaultCantidad.toString(),
    );
  }

  @override
  void dispose() {
    _cantidadController.dispose();
    super.dispose();
  }

  bool get _canConfirm =>
      _productoSeleccionado != null && _marcaSeleccionada != null;

  void _confirm() {
    if (!_canConfirm) return;

    final cantidad = double.tryParse(_cantidadController.text) ?? 1;
    if (cantidad <= 0) return;

    Navigator.pop(
      context,
      ProductSelection(
        item: _productoSeleccionado!,
        marca: _marcaSeleccionada!,
        cantidad: cantidad,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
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
          // Título
          Text(
            widget.title,
            style: theme.textTheme.titleLarge?.copyWith(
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
            value: _productoSeleccionado,
            hint: const Text('Seleccione un producto'),
            items: widget.productos
                .map(
                  (p) => DropdownMenuItem(
                    value: p,
                    child: Text(p.nombre),
                  ),
                )
                .toList(),
            onChanged: (value) {
              setState(() {
                _productoSeleccionado = value;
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
            value: _marcaSeleccionada,
            hint: const Text('Seleccione una marca'),
            items: widget.marcas
                .map(
                  (m) => DropdownMenuItem(
                    value: m,
                    child: Text(m.nombre),
                  ),
                )
                .toList(),
            onChanged: (value) {
              setState(() {
                _marcaSeleccionada = value;
              });
            },
          ),
          const SizedBox(height: GustaguaSpacing.md),

          // Campo de cantidad
          TextFormField(
            controller: _cantidadController,
            decoration: const InputDecoration(
              labelText: 'Cantidad',
              border: OutlineInputBorder(),
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
                onPressed: _canConfirm ? _confirm : null,
                child: Text(widget.confirmLabel),
              ),
            ],
          ),
          const SizedBox(height: GustaguaSpacing.md),
        ],
      ),
    );
  }
}
