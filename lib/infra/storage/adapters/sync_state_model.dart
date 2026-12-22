import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'sync_state_model.g.dart';

/// Estado de sincronización de un catálogo.
@HiveType(typeId: 32)
enum SyncStatus {
  @HiveField(0)
  idle,

  @HiveField(1)
  syncing,

  @HiveField(2)
  success,

  @HiveField(3)
  error,
}

/// Modelo Hive para estado de sincronización de catálogos.
@HiveType(typeId: 31)
class SyncStateModel extends HiveObject with LocalOnlyModel, SyncableModel {
  @HiveField(0)
  final String catalogName;

  @HiveField(1)
  final DateTime? lastSyncAt;

  @HiveField(2)
  final DateTime? lastUpdatedAt;

  @HiveField(3)
  final SyncStatus status;

  @HiveField(4)
  final String? errorMessage;

  @HiveField(5)
  final int syncCount;

  @HiveField(6)
  final int itemCount;

  @HiveField(7)
  final Duration? lastSyncDuration;

  @HiveField(8)
  @override
  final DateTime updatedAt;

  @HiveField(9)
  @override
  final int schemaVersion;

  /// Versión local del catálogo (para comparar con servidor).
  @HiveField(10)
  final int localVersion;

  /// Cursor del servidor de la bajada de catálogos (SYNC-28). Solo lo usa la
  /// fila de metadatos de la bajada; es texto opaco que el teléfono guarda y
  /// devuelve tal cual. Registros viejos: `null`.
  @HiveField(11)
  final String? serverCursor;

  /// Usuario al que pertenece lo bajado (SYNC-28). Registros viejos: `null`
  /// (dueño desconocido).
  @HiveField(12)
  final String? ownerId;

  SyncStateModel({
    required this.catalogName,
    this.lastSyncAt,
    this.lastUpdatedAt,
    this.status = SyncStatus.idle,
    this.errorMessage,
    this.syncCount = 0,
    this.itemCount = 0,
    this.lastSyncDuration,
    required this.updatedAt,
    this.schemaVersion = 1,
    this.localVersion = 0,
    this.serverCursor,
    this.ownerId,
  });

  /// Crea una copia con campos actualizados.
  SyncStateModel copyWith({
    String? catalogName,
    DateTime? lastSyncAt,
    DateTime? lastUpdatedAt,
    SyncStatus? status,
    String? errorMessage,
    int? syncCount,
    int? itemCount,
    Duration? lastSyncDuration,
    DateTime? updatedAt,
    int? schemaVersion,
    int? localVersion,
    String? serverCursor,
    String? ownerId,
  }) {
    return SyncStateModel(
      catalogName: catalogName ?? this.catalogName,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      status: status ?? this.status,
      errorMessage: errorMessage ?? this.errorMessage,
      syncCount: syncCount ?? this.syncCount,
      itemCount: itemCount ?? this.itemCount,
      lastSyncDuration: lastSyncDuration ?? this.lastSyncDuration,
      updatedAt: updatedAt ?? DateTime.now(),
      schemaVersion: schemaVersion ?? this.schemaVersion,
      localVersion: localVersion ?? this.localVersion,
      serverCursor: serverCursor ?? this.serverCursor,
      ownerId: ownerId ?? this.ownerId,
    );
  }

  /// Verifica si necesita sincronización (más de 6 horas desde última sync).
  bool get needsSync {
    if (lastSyncAt == null) return true;
    final elapsed = DateTime.now().difference(lastSyncAt!);
    return elapsed.inHours >= 6;
  }

  /// Verifica si hay error.
  bool get hasError => status == SyncStatus.error && errorMessage != null;
}
