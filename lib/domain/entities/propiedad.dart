import 'package:equatable/equatable.dart';

/// Entidad de propiedad medible del dominio.
class Propiedad extends Equatable {
  final String id;
  final String nombre;
  final String? descripcion;
  final String? unidad;
  final double? valorMinGlobal;
  final double? valorMaxGlobal;
  final String? categoria;
  final int orden;
  final bool activo;

  const Propiedad({
    required this.id,
    required this.nombre,
    this.descripcion,
    this.unidad,
    this.valorMinGlobal,
    this.valorMaxGlobal,
    this.categoria,
    this.orden = 0,
    this.activo = true,
  });

  /// Verifica si un valor está dentro del rango global.
  bool isInRange(double value) {
    if (valorMinGlobal != null && value < valorMinGlobal!) return false;
    if (valorMaxGlobal != null && value > valorMaxGlobal!) return false;
    return true;
  }

  @override
  List<Object?> get props => [
    id,
    nombre,
    descripcion,
    unidad,
    valorMinGlobal,
    valorMaxGlobal,
    categoria,
    orden,
    activo,
  ];
}
