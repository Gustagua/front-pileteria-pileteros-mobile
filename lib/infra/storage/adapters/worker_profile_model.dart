import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'worker_profile_model.g.dart';

/// Modelo Hive para el perfil del trabajador autenticado.
@HiveType(typeId: 3)
class WorkerProfileModel extends HiveObject
    with HiveEntityModel<WorkerProfile>, SyncableModel {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final String? nombre;

  @HiveField(2)
  final String? apellido;

  @HiveField(3)
  final String? email;

  @HiveField(4)
  final String? telefono;

  @HiveField(5)
  final List<String> roles;

  @HiveField(6)
  final bool activo;

  @HiveField(7)
  @override
  final DateTime updatedAt;

  @HiveField(8)
  final int schemaVersion;

  WorkerProfileModel({
    required this.id,
    this.nombre,
    this.apellido,
    this.email,
    this.telefono,
    this.roles = const [],
    this.activo = true,
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  String get nombreCompleto {
    final parts = [nombre, apellido].whereType<String>().toList();
    return parts.isEmpty ? email ?? id : parts.join(' ');
  }

  /// Convierte desde entidad de dominio.
  factory WorkerProfileModel.fromEntity(WorkerProfile profile) {
    return WorkerProfileModel(
      id: profile.id,
      nombre: profile.nombre,
      apellido: profile.apellido,
      email: profile.email,
      telefono: profile.telefono,
      activo: profile.activo,
      updatedAt: profile.updatedAt,
    );
  }

  /// Convierte a entidad de dominio.
  @override
  WorkerProfile toEntity() {
    return WorkerProfile(
      id: id,
      nombre: nombre ?? '',
      apellido: apellido,
      email: email,
      telefono: telefono,
      activo: activo,
      updatedAt: updatedAt,
      createdAt: updatedAt,
    );
  }
}
