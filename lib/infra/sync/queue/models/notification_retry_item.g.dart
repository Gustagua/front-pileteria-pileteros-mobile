// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'notification_retry_item.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class NotificationRetryItemAdapter extends TypeAdapter<NotificationRetryItem> {
  @override
  final int typeId = 62;

  @override
  NotificationRetryItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return NotificationRetryItem(
      clientLocalId: fields[0] as String,
      notificationId: fields[1] as int,
      userId: fields[2] as String,
      action: fields[3] as NotificationRetryAction,
      status: fields[4] as QueueStatus,
      attemptCount: fields[5] as int,
      nextRetryAt: fields[6] as DateTime?,
      lastError: fields[7] as String?,
      createdAt: fields[8] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, NotificationRetryItem obj) {
    writer
      ..writeByte(9)
      ..writeByte(0)
      ..write(obj.clientLocalId)
      ..writeByte(1)
      ..write(obj.notificationId)
      ..writeByte(2)
      ..write(obj.userId)
      ..writeByte(3)
      ..write(obj.action)
      ..writeByte(4)
      ..write(obj.status)
      ..writeByte(5)
      ..write(obj.attemptCount)
      ..writeByte(6)
      ..write(obj.nextRetryAt)
      ..writeByte(7)
      ..write(obj.lastError)
      ..writeByte(8)
      ..write(obj.createdAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotificationRetryItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class NotificationRetryActionAdapter
    extends TypeAdapter<NotificationRetryAction> {
  @override
  final int typeId = 63;

  @override
  NotificationRetryAction read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return NotificationRetryAction.markAsRead;
      case 1:
        return NotificationRetryAction.delete;
      case 2:
        return NotificationRetryAction.markAllAsRead;
      case 3:
        return NotificationRetryAction.deleteAll;
      case 4:
        return NotificationRetryAction.deleteRead;
      default:
        return NotificationRetryAction.markAsRead;
    }
  }

  @override
  void write(BinaryWriter writer, NotificationRetryAction obj) {
    switch (obj) {
      case NotificationRetryAction.markAsRead:
        writer.writeByte(0);
        break;
      case NotificationRetryAction.delete:
        writer.writeByte(1);
        break;
      case NotificationRetryAction.markAllAsRead:
        writer.writeByte(2);
        break;
      case NotificationRetryAction.deleteAll:
        writer.writeByte(3);
        break;
      case NotificationRetryAction.deleteRead:
        writer.writeByte(4);
        break;
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotificationRetryActionAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
