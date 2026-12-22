// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_state_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class SyncStateModelAdapter extends TypeAdapter<SyncStateModel> {
  @override
  final typeId = 31;

  @override
  SyncStateModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return SyncStateModel(
      catalogName: fields[0] as String,
      lastSyncAt: fields[1] as DateTime?,
      lastUpdatedAt: fields[2] as DateTime?,
      status: fields[3] == null ? SyncStatus.idle : fields[3] as SyncStatus,
      errorMessage: fields[4] as String?,
      syncCount: fields[5] == null ? 0 : (fields[5] as num).toInt(),
      itemCount: fields[6] == null ? 0 : (fields[6] as num).toInt(),
      lastSyncDuration: fields[7] as Duration?,
      updatedAt: fields[8] as DateTime,
      schemaVersion: fields[9] == null ? 1 : (fields[9] as num).toInt(),
      localVersion: fields[10] == null ? 0 : (fields[10] as num).toInt(),
      serverCursor: fields[11] as String?,
      ownerId: fields[12] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, SyncStateModel obj) {
    writer
      ..writeByte(13)
      ..writeByte(0)
      ..write(obj.catalogName)
      ..writeByte(1)
      ..write(obj.lastSyncAt)
      ..writeByte(2)
      ..write(obj.lastUpdatedAt)
      ..writeByte(3)
      ..write(obj.status)
      ..writeByte(4)
      ..write(obj.errorMessage)
      ..writeByte(5)
      ..write(obj.syncCount)
      ..writeByte(6)
      ..write(obj.itemCount)
      ..writeByte(7)
      ..write(obj.lastSyncDuration)
      ..writeByte(8)
      ..write(obj.updatedAt)
      ..writeByte(9)
      ..write(obj.schemaVersion)
      ..writeByte(10)
      ..write(obj.localVersion)
      ..writeByte(11)
      ..write(obj.serverCursor)
      ..writeByte(12)
      ..write(obj.ownerId);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncStateModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class SyncStatusAdapter extends TypeAdapter<SyncStatus> {
  @override
  final typeId = 32;

  @override
  SyncStatus read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return SyncStatus.idle;
      case 1:
        return SyncStatus.syncing;
      case 2:
        return SyncStatus.success;
      case 3:
        return SyncStatus.error;
      default:
        return SyncStatus.idle;
    }
  }

  @override
  void write(BinaryWriter writer, SyncStatus obj) {
    switch (obj) {
      case SyncStatus.idle:
        writer.writeByte(0);
      case SyncStatus.syncing:
        writer.writeByte(1);
      case SyncStatus.success:
        writer.writeByte(2);
      case SyncStatus.error:
        writer.writeByte(3);
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncStatusAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
