// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'visita_state_cache.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class VisitaActivaAdapter extends TypeAdapter<VisitaActiva> {
  @override
  final int typeId = 65;

  @override
  VisitaActiva read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return VisitaActiva(
      visitaId: fields[0] as String,
      cuentaId: fields[1] as String,
      cuentaNombre: fields[2] as String,
      pileteroId: fields[3] as String,
      entradaTimestamp: fields[4] as DateTime,
      observacionEntrada: fields[5] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, VisitaActiva obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.visitaId)
      ..writeByte(1)
      ..write(obj.cuentaId)
      ..writeByte(2)
      ..write(obj.cuentaNombre)
      ..writeByte(3)
      ..write(obj.pileteroId)
      ..writeByte(4)
      ..write(obj.entradaTimestamp)
      ..writeByte(5)
      ..write(obj.observacionEntrada);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VisitaActivaAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
