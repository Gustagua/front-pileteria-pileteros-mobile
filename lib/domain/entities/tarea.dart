import 'package:equatable/equatable.dart';

/// Entidad de tarea del dominio.
class Tarea extends Equatable {
  final String id;
  final String nombre;
  final String? descripcion;
  final String? unidad;
  final double? valorMin;
  final double? valorMax;
  final bool requiereValor;
  final String? categoria;
  final int orden;
  final bool activo;

  const Tarea({
    required this.id,
    required this.nombre,
    this.descripcion,
    this.unidad,
    this.valorMin,
    this.valorMax,
    this.requiereValor = false,
    this.categoria,
    this.orden = 0,
    this.activo = true,
  });

  @override
  List<Object?> get props => [
    id,
    nombre,
    descripcion,
    unidad,
    valorMin,
    valorMax,
    requiereValor,
    categoria,
    orden,
    activo,
  ];
}
