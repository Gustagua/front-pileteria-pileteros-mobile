// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'queue_item_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class QueueItemModelAdapter extends TypeAdapter<QueueItemModel> {
  @override
  final int typeId = 15;

  @override
  QueueItemModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return QueueItemModel(
      id: fields[0] as String,
      type: fields[1] as QueueItemType,
      localId: fields[2] as String,
      payload: fields[3] as String,
      status: fields[4] as QueueItemStatus,
      retryCount: fields[5] as int,
      maxRetries: fields[6] as int,
      lastAttemptAt: fields[7] as DateTime?,
      nextRetryAt: fields[8] as DateTime?,
      errorMessage: fields[9] as String?,
      remoteId: fields[10] as String?,
      createdAt: fields[11] as DateTime,
      updatedAt: fields[12] as DateTime,
      priority: fields[13] as int,
      metadata: (fields[14] as Map?)?.cast<String, dynamic>(),
      schemaVersion: fields[15] as int,
    );
  }

  @override
  void write(BinaryWriter writer, QueueItemModel obj) {
    writer
      ..writeByte(16)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.type)
      ..writeByte(2)
      ..write(obj.localId)
      ..writeByte(3)
      ..write(obj.payload)
      ..writeByte(4)
      ..write(obj.status)
      ..writeByte(5)
      ..write(obj.retryCount)
      ..writeByte(6)
      ..write(obj.maxRetries)
      ..writeByte(7)
      ..write(obj.lastAttemptAt)
      ..writeByte(8)
      ..write(obj.nextRetryAt)
      ..writeByte(9)
      ..write(obj.errorMessage)
      ..writeByte(10)
      ..write(obj.remoteId)
      ..writeByte(11)
      ..write(obj.createdAt)
      ..writeByte(12)
      ..write(obj.updatedAt)
      ..writeByte(13)
      ..write(obj.priority)
      ..writeByte(14)
      ..write(obj.metadata)
      ..writeByte(15)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QueueItemModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class QueueItemStatusAdapter extends TypeAdapter<QueueItemStatus> {
  @override
  final int typeId = 18;

  @override
  QueueItemStatus read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return QueueItemStatus.pending;
      case 1:
        return QueueItemStatus.uploading;
      case 2:
        return QueueItemStatus.retrying;
      case 3:
        return QueueItemStatus.failed;
      case 4:
        return QueueItemStatus.completed;
      default:
        return QueueItemStatus.pending;
    }
  }

  @override
  void write(BinaryWriter writer, QueueItemStatus obj) {
    switch (obj) {
      case QueueItemStatus.pending:
        writer.writeByte(0);
        break;
      case QueueItemStatus.uploading:
        writer.writeByte(1);
        break;
      case QueueItemStatus.retrying:
        writer.writeByte(2);
        break;
      case QueueItemStatus.failed:
        writer.writeByte(3);
        break;
      case QueueItemStatus.completed:
        writer.writeByte(4);
        break;
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QueueItemStatusAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class QueueItemTypeAdapter extends TypeAdapter<QueueItemType> {
  @override
  final int typeId = 17;

  @override
  QueueItemType read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return QueueItemType.report;
      case 1:
        return QueueItemType.photo;
      default:
        return QueueItemType.report;
    }
  }

  @override
  void write(BinaryWriter writer, QueueItemType obj) {
    switch (obj) {
      case QueueItemType.report:
        writer.writeByte(0);
        break;
      case QueueItemType.photo:
        writer.writeByte(1);
        break;
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QueueItemTypeAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
