import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'session_model.g.dart';

/// Modelo Hive para sesión del usuario.
/// Almacenado encriptado en session_box.
@HiveType(typeId: 33)
class SessionModel extends HiveObject with LocalOnlyModel {
  @HiveField(0)
  final String userId;

  @HiveField(1)
  final String? accessToken;

  @HiveField(2)
  final String? refreshToken;

  @HiveField(3)
  final DateTime? expiresAt;

  @HiveField(4)
  final String? email;

  @HiveField(5)
  final DateTime? lastActivityAt;

  @HiveField(6)
  final String? deviceId;

  @HiveField(7)
  @override
  final int schemaVersion;

  SessionModel({
    required this.userId,
    this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.email,
    this.lastActivityAt,
    this.deviceId,
    this.schemaVersion = 1,
  });

  /// Crea una copia con campos actualizados.
  SessionModel copyWith({
    String? userId,
    String? accessToken,
    String? refreshToken,
    DateTime? expiresAt,
    String? email,
    DateTime? lastActivityAt,
    String? deviceId,
    int? schemaVersion,
  }) {
    return SessionModel(
      userId: userId ?? this.userId,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiresAt: expiresAt ?? this.expiresAt,
      email: email ?? this.email,
      lastActivityAt: lastActivityAt ?? this.lastActivityAt,
      deviceId: deviceId ?? this.deviceId,
      schemaVersion: schemaVersion ?? this.schemaVersion,
    );
  }

  /// Verifica si la sesión está expirada.
  bool get isExpired {
    if (expiresAt == null) return false;
    return DateTime.now().isAfter(expiresAt!);
  }

  /// Verifica si la sesión necesita refresh (5 minutos antes de expirar).
  bool get needsRefresh {
    if (expiresAt == null) return false;
    final refreshThreshold = expiresAt!.subtract(const Duration(minutes: 5));
    return DateTime.now().isAfter(refreshThreshold);
  }

  /// Verifica si la sesión es válida.
  bool get isValid {
    return accessToken != null && !isExpired;
  }
}
