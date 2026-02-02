// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'queue_status.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class QueueStatusAdapter extends TypeAdapter<QueueStatus> {
  @override
  final int typeId = 64;

  @override
  QueueStatus read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return QueueStatus.pending;
      case 1:
        return QueueStatus.processing;
      case 2:
        return QueueStatus.retrying;
      case 3:
        return QueueStatus.completed;
      case 4:
        return QueueStatus.failed;
      default:
        return QueueStatus.pending;
    }
  }

  @override
  void write(BinaryWriter writer, QueueStatus obj) {
    switch (obj) {
      case QueueStatus.pending:
        writer.writeByte(0);
        break;
      case QueueStatus.processing:
        writer.writeByte(1);
        break;
      case QueueStatus.retrying:
        writer.writeByte(2);
        break;
      case QueueStatus.completed:
        writer.writeByte(3);
        break;
      case QueueStatus.failed:
        writer.writeByte(4);
        break;
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QueueStatusAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
