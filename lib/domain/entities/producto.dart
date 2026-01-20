import 'package:equatable/equatable.dart';

/// Entidad de producto químico del dominio.
class Producto extends Equatable {
  final String id;
  final String nombre;
  final String? descripcion;
  final String? marcaNombre;
  final String? categoriaNombre;
  final String? unidadSimbolo;
  final bool activo;

  const Producto({
    required this.id,
    required this.nombre,
    this.descripcion,
    this.marcaNombre,
    this.categoriaNombre,
    this.unidadSimbolo,
    this.activo = true,
  });

  @override
  List<Object?> get props => [
    id,
    nombre,
    descripcion,
    marcaNombre,
    categoriaNombre,
    unidadSimbolo,
    activo,
  ];
}
