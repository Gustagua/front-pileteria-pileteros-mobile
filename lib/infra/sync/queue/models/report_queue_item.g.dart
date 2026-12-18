// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'report_queue_item.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class ReportQueueItemAdapter extends TypeAdapter<ReportQueueItem> {
  @override
  final int typeId = 70;

  @override
  ReportQueueItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return ReportQueueItem(
      clientLocalId: fields[0] as String,
      reporteLocalId: fields[1] as String,
      piscinaId: fields[2] as String,
      cuentaId: fields[3] as String,
      fechaVisita: fields[4] as DateTime,
      payload: fields[5] as String,
      imagePaths: (fields[6] as List).cast<String>(),
      imageUrls: (fields[7] as List).cast<String>(),
      remoteId: fields[8] as String?,
      status: fields[9] as QueueStatus,
      attemptCount: fields[10] as int,
      maxAttempts: fields[11] as int,
      nextRetryAt: fields[12] as DateTime?,
      lastError: fields[13] as String?,
      createdAt: fields[14] as DateTime?,
      missingPhotoPaths: (fields[15] as List?)?.cast<String>() ?? const [],
      processingStartedAt: fields[16] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, ReportQueueItem obj) {
    writer
      ..writeByte(17)
      ..writeByte(0)
      ..write(obj.clientLocalId)
      ..writeByte(1)
      ..write(obj.reporteLocalId)
      ..writeByte(2)
      ..write(obj.piscinaId)
      ..writeByte(3)
      ..write(obj.cuentaId)
      ..writeByte(4)
      ..write(obj.fechaVisita)
      ..writeByte(5)
      ..write(obj.payload)
      ..writeByte(6)
      ..write(obj.imagePaths)
      ..writeByte(7)
      ..write(obj.imageUrls)
      ..writeByte(8)
      ..write(obj.remoteId)
      ..writeByte(9)
      ..write(obj.status)
      ..writeByte(10)
      ..write(obj.attemptCount)
      ..writeByte(11)
      ..write(obj.maxAttempts)
      ..writeByte(12)
      ..write(obj.nextRetryAt)
      ..writeByte(13)
      ..write(obj.lastError)
      ..writeByte(14)
      ..write(obj.createdAt)
      ..writeByte(15)
      ..write(obj.missingPhotoPaths)
      ..writeByte(16)
      ..write(obj.processingStartedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReportQueueItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
