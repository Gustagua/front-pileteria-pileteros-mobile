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

  /// Nombre del producto (snapshot) - ahora es directamente la categoría.
  String get nombreSnapshot => item.nombre;

  /// Nombre de la marca (snapshot).
  String get marcaSnapshot => marca.nombre;
}

/// Muestra un bottom sheet para seleccionar un producto con cantidad.
///
/// NOTA: Versión simplificada temporal (hasta implementación del módulo stock).
/// Solo muestra selector de producto (que es la categoría) y cantidad.
/// La marca se asigna automáticamente como "Sin Marca" (primera de la lista).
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
  List<UnidadMedida> unidades = const [],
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
      unidades: unidades,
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
    required this.unidades,
    required this.title,
    required this.confirmLabel,
    required this.defaultCantidad,
  });

  final List<Item> productos;
  final List<Marca> marcas;
  final List<UnidadMedida> unidades;
  final String title;
  final String confirmLabel;
  final double defaultCantidad;

  @override
  State<_ProductSelectorSheet> createState() => _ProductSelectorSheetState();
}

class _ProductSelectorSheetState extends State<_ProductSelectorSheet> {
  Item? _productoSeleccionado;
  late TextEditingController _cantidadController;

  Map<int, UnidadMedida> get _unidadesMap {
    return {for (final u in widget.unidades) u.id: u};
  }

  /// Marca por defecto: "Sin Marca" (primera de la lista o la que tenga id=1).
  Marca get _marcaPorDefecto {
    // Buscar "Sin Marca" por id o nombre
    return widget.marcas.firstWhere(
      (m) => m.id == 1 || m.nombre.toLowerCase() == 'sin marca',
      orElse: () => widget.marcas.first,
    );
  }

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

  bool get _canConfirm => _productoSeleccionado != null;

  String? get _unidadSeleccionada {
    final unidadId = _productoSeleccionado?.unidadMedidaId;
    if (unidadId == null) return null;
    return _unidadesMap[unidadId]?.abreviatura;
  }

  void _confirm() {
    if (!_canConfirm) return;

    final cantidad = double.tryParse(_cantidadController.text) ?? 1;
    if (cantidad <= 0) return;

    Navigator.pop(
      context,
      ProductSelection(
        item: _productoSeleccionado!,
        marca: _marcaPorDefecto,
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

          // Selector de producto (simplificado: muestra solo el tipo/categoría)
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

          // Campo de cantidad
          TextFormField(
            controller: _cantidadController,
            decoration: InputDecoration(
              labelText:
                  'Cantidad${_unidadSeleccionada != null ? ' ($_unidadSeleccionada)' : ''}',
              border: const OutlineInputBorder(),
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
