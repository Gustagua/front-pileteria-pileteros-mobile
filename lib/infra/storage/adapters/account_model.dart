import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'account_model.g.dart';

/// Modelo Hive para cuentas de clientes.
/// Corresponde a la entidad `Cuenta` del core (tabla clients.cuentas).
@HiveType(typeId: 0)
class AccountModel extends HiveObject
    with HiveEntityModel<Cuenta>, SyncableModel {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final String nombre;

  @HiveField(2)
  final String? direccion;

  @HiveField(3)
  final String? telefono;

  @HiveField(4)
  final String? email;

  @HiveField(5)
  final String tipo;

  @HiveField(6)
  final bool activo;

  @HiveField(7)
  @override
  final DateTime updatedAt;

  @HiveField(8)
  final int schemaVersion;

  AccountModel({
    required this.id,
    required this.nombre,
    this.direccion,
    this.telefono,
    this.email,
    this.tipo = 'empresa',
    this.activo = true,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Convierte desde entidad de dominio.
  factory AccountModel.fromEntity(Cuenta cuenta) {
    return AccountModel(
      id: cuenta.id,
      nombre: cuenta.nombre,
      direccion: cuenta.direccion,
      telefono: cuenta.telefono,
      email: cuenta.email,
      tipo: cuenta.tipo.value,
      activo: cuenta.activo,
      updatedAt: cuenta.updatedAt,
    );
  }

  @override
  Cuenta toEntity() {
    return Cuenta(
      id: id,
      nombre: nombre,
      tipo: TipoCuenta.fromString(tipo),
      direccion: direccion,
      telefono: telefono,
      email: email,
      activo: activo,
      createdAt: updatedAt,
      updatedAt: updatedAt,
    );
  }
}
