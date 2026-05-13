// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'visita_queue_item.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class VisitaQueueItemAdapter extends TypeAdapter<VisitaQueueItem> {
  @override
  final int typeId = 60;

  @override
  VisitaQueueItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return VisitaQueueItem(
      clientLocalId: fields[0] as String,
      visitaId: fields[1] as String,
      pileteroId: fields[2] as String,
      cuentaId: fields[3] as String,
      tipo: fields[4] as String,
      timestamp: fields[5] as DateTime,
      latitud: fields[6] as double?,
      longitud: fields[7] as double?,
      precisionMetros: fields[8] as int?,
      status: fields[9] as QueueStatus,
      attemptCount: fields[10] as int,
      nextRetryAt: fields[11] as DateTime?,
      lastError: fields[12] as String?,
      processingStartedAt: fields[14] as DateTime?,
      createdAt: fields[13] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, VisitaQueueItem obj) {
    writer
      ..writeByte(15)
      ..writeByte(0)
      ..write(obj.clientLocalId)
      ..writeByte(1)
      ..write(obj.visitaId)
      ..writeByte(2)
      ..write(obj.pileteroId)
      ..writeByte(3)
      ..write(obj.cuentaId)
      ..writeByte(4)
      ..write(obj.tipo)
      ..writeByte(5)
      ..write(obj.timestamp)
      ..writeByte(6)
      ..write(obj.latitud)
      ..writeByte(7)
      ..write(obj.longitud)
      ..writeByte(8)
      ..write(obj.precisionMetros)
      ..writeByte(9)
      ..write(obj.status)
      ..writeByte(10)
      ..write(obj.attemptCount)
      ..writeByte(11)
      ..write(obj.nextRetryAt)
      ..writeByte(12)
      ..write(obj.lastError)
      ..writeByte(13)
      ..write(obj.createdAt)
      ..writeByte(14)
      ..write(obj.processingStartedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VisitaQueueItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
