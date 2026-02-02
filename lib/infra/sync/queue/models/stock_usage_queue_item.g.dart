// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stock_usage_queue_item.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class StockUsageQueueItemAdapter extends TypeAdapter<StockUsageQueueItem> {
  @override
  final int typeId = 61;

  @override
  StockUsageQueueItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return StockUsageQueueItem(
      clientLocalId: fields[0] as String,
      pileteroId: fields[1] as String,
      cuentaId: fields[2] as String,
      itemId: fields[3] as String,
      cantidad: fields[4] as int,
      timestamp: fields[5] as DateTime,
      reporteLocalId: fields[6] as String?,
      visitaId: fields[7] as String?,
      observacion: fields[8] as String?,
      status: fields[9] as QueueStatus,
      attemptCount: fields[10] as int,
      nextRetryAt: fields[11] as DateTime?,
      lastError: fields[12] as String?,
      createdAt: fields[13] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, StockUsageQueueItem obj) {
    writer
      ..writeByte(14)
      ..writeByte(0)
      ..write(obj.clientLocalId)
      ..writeByte(1)
      ..write(obj.pileteroId)
      ..writeByte(2)
      ..write(obj.cuentaId)
      ..writeByte(3)
      ..write(obj.itemId)
      ..writeByte(4)
      ..write(obj.cantidad)
      ..writeByte(5)
      ..write(obj.timestamp)
      ..writeByte(6)
      ..write(obj.reporteLocalId)
      ..writeByte(7)
      ..write(obj.visitaId)
      ..writeByte(8)
      ..write(obj.observacion)
      ..writeByte(9)
      ..write(obj.status)
      ..writeByte(10)
      ..write(obj.attemptCount)
      ..writeByte(11)
      ..write(obj.nextRetryAt)
      ..writeByte(12)
      ..write(obj.lastError)
      ..writeByte(13)
      ..write(obj.createdAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StockUsageQueueItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
