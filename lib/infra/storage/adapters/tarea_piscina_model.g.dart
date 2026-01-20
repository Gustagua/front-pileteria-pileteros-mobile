// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tarea_piscina_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class TareaPiscinaModelAdapter extends TypeAdapter<TareaPiscinaModel> {
  @override
  final int typeId = 20;

  @override
  TareaPiscinaModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return TareaPiscinaModel(
      tareaId: fields[0] as int,
      piscinaId: fields[1] as int,
      obligatorio: fields[2] as bool,
      updatedAt: fields[3] as DateTime,
      schemaVersion: fields[4] as int,
    );
  }

  @override
  void write(BinaryWriter writer, TareaPiscinaModel obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.tareaId)
      ..writeByte(1)
      ..write(obj.piscinaId)
      ..writeByte(2)
      ..write(obj.obligatorio)
      ..writeByte(3)
      ..write(obj.updatedAt)
      ..writeByte(4)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TareaPiscinaModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
