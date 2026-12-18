// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'add_product_queue_item.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class AddProductQueueItemAdapter extends TypeAdapter<AddProductQueueItem> {
  @override
  final int typeId = 69;

  @override
  AddProductQueueItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return AddProductQueueItem(
      clientLocalId: fields[0] as String,
      reporteId: fields[1] as int,
      itemId: fields[2] as int,
      cantidadUsada: fields[3] as double,
      nombreSnapshot: fields[4] as String,
      marcaSnapshot: fields[5] as String,
      addedAt: fields[6] as DateTime,
      pileteroId: fields[7] as String,
      status: fields[8] as QueueStatus,
      attemptCount: fields[9] as int,
      nextRetryAt: fields[10] as DateTime?,
      lastError: fields[11] as String?,
      createdAt: fields[12] as DateTime?,
      processingStartedAt: fields[13] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, AddProductQueueItem obj) {
    writer
      ..writeByte(14)
      ..writeByte(0)
      ..write(obj.clientLocalId)
      ..writeByte(1)
      ..write(obj.reporteId)
      ..writeByte(2)
      ..write(obj.itemId)
      ..writeByte(3)
      ..write(obj.cantidadUsada)
      ..writeByte(4)
      ..write(obj.nombreSnapshot)
      ..writeByte(5)
      ..write(obj.marcaSnapshot)
      ..writeByte(6)
      ..write(obj.addedAt)
      ..writeByte(7)
      ..write(obj.pileteroId)
      ..writeByte(8)
      ..write(obj.status)
      ..writeByte(9)
      ..write(obj.attemptCount)
      ..writeByte(10)
      ..write(obj.nextRetryAt)
      ..writeByte(11)
      ..write(obj.lastError)
      ..writeByte(12)
      ..write(obj.createdAt)
      ..writeByte(13)
      ..write(obj.processingStartedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AddProductQueueItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
