import 'package:gustagua_core/gustagua_core.dart';

/// Producto usado en un reporte.
///
/// Contiene la información del producto, marca y cantidad utilizada.
class ProductoUsado {
  ProductoUsado({
    required this.producto,
    required this.marca,
    required this.cantidad,
  });

  final Item producto;
  final Marca marca;
  final double cantidad;

  /// Descripción completa para mostrar en UI.
  String get descripcionCompleta =>
      '${producto.nombre} (${marca.nombre}): ${cantidad.toStringAsFixed(1)}';

  /// Crea una copia con campos actualizados.
  ProductoUsado copyWith({
    Item? producto,
    Marca? marca,
    double? cantidad,
  }) {
    return ProductoUsado(
      producto: producto ?? this.producto,
      marca: marca ?? this.marca,
      cantidad: cantidad ?? this.cantidad,
    );
  }

  /// Convierte a JSON para envío al servidor.
  Map<String, dynamic> toJson() {
    return {
      'item_id': producto.id,
      'marca_id': marca.id,
      'cantidad': cantidad,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ProductoUsado &&
        other.producto.id == producto.id &&
        other.marca.id == marca.id;
  }

  @override
  int get hashCode => Object.hash(producto.id, marca.id);
}
