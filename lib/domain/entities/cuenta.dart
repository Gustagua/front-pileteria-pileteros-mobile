import 'package:equatable/equatable.dart';

/// Entidad de cuenta/hotel del dominio.
class Cuenta extends Equatable {
  final String id;
  final String nombre;
  final String? direccion;
  final String? telefono;
  final bool activo;

  const Cuenta({
    required this.id,
    required this.nombre,
    this.direccion,
    this.telefono,
    this.activo = true,
  });

  @override
  List<Object?> get props => [id, nombre, direccion, telefono, activo];
}
