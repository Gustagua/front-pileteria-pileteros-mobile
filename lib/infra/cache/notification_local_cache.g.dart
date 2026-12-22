// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'notification_local_cache.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class NotificationLocalStateAdapter
    extends TypeAdapter<NotificationLocalState> {
  @override
  final typeId = 66;

  @override
  NotificationLocalState read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return NotificationLocalState(
      notificationId: (fields[0] as num).toInt(),
      isReadLocally: fields[1] == null ? false : fields[1] as bool,
      isDeletedLocally: fields[2] == null ? false : fields[2] as bool,
      lastModified: fields[3] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, NotificationLocalState obj) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(obj.notificationId)
      ..writeByte(1)
      ..write(obj.isReadLocally)
      ..writeByte(2)
      ..write(obj.isDeletedLocally)
      ..writeByte(3)
      ..write(obj.lastModified);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotificationLocalStateAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class NotificationBatchActionAdapter
    extends TypeAdapter<NotificationBatchAction> {
  @override
  final typeId = 67;

  @override
  NotificationBatchAction read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return NotificationBatchAction(
      action: fields[0] as NotificationBatchActionType,
      timestamp: fields[1] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, NotificationBatchAction obj) {
    writer
      ..writeByte(2)
      ..writeByte(0)
      ..write(obj.action)
      ..writeByte(1)
      ..write(obj.timestamp);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotificationBatchActionAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class NotificationBatchActionTypeAdapter
    extends TypeAdapter<NotificationBatchActionType> {
  @override
  final typeId = 68;

  @override
  NotificationBatchActionType read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return NotificationBatchActionType.markAllAsRead;
      case 1:
        return NotificationBatchActionType.deleteAll;
      case 2:
        return NotificationBatchActionType.deleteRead;
      default:
        return NotificationBatchActionType.markAllAsRead;
    }
  }

  @override
  void write(BinaryWriter writer, NotificationBatchActionType obj) {
    switch (obj) {
      case NotificationBatchActionType.markAllAsRead:
        writer.writeByte(0);
      case NotificationBatchActionType.deleteAll:
        writer.writeByte(1);
      case NotificationBatchActionType.deleteRead:
        writer.writeByte(2);
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotificationBatchActionTypeAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
