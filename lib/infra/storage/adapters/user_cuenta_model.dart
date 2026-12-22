import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'user_cuenta_model.g.dart';

/// Modelo Hive para relación usuario-cuenta (qué cuentas atiende el piletero).
@HiveType(typeId: 30)
class UserCuentaModel extends HiveObject with SyncableModel {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final String userId;

  @HiveField(2)
  final String cuentaId;

  @HiveField(3)
  final bool activo;

  @HiveField(4)
  @override
  final DateTime updatedAt;

  @HiveField(5)
  final int schemaVersion;

  UserCuentaModel({
    required this.id,
    required this.userId,
    required this.cuentaId,
    this.activo = true,
    required this.updatedAt,
    this.schemaVersion = 1,
  });
}
