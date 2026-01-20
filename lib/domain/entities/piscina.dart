import 'package:equatable/equatable.dart';

/// Entidad de piscina del dominio.
class Piscina extends Equatable {
  final String id;
  final String cuentaId;
  final String nombre;
  final String? ubicacion;
  final double? volumenLitros;
  final String? tipo;
  final bool activo;

  const Piscina({
    required this.id,
    required this.cuentaId,
    required this.nombre,
    this.ubicacion,
    this.volumenLitros,
    this.tipo,
    this.activo = true,
  });

  @override
  List<Object?> get props => [
    id,
    cuentaId,
    nombre,
    ubicacion,
    volumenLitros,
    tipo,
    activo,
  ];
}
