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
      tipoFrecuencia: fields[5] as String?,
      diasSemana: (fields[6] as List?)?.cast<int>(),
      intervalo: fields[7] as int,
      prioridad: fields[8] as int?,
      ultimaEjecucion: fields[9] as DateTime?,
      activo: fields[10] as bool,
      diaDelMes: fields[11] as int?,
    );
  }

  @override
  void write(BinaryWriter writer, TareaPiscinaModel obj) {
    writer
      ..writeByte(12)
      ..writeByte(0)
      ..write(obj.tareaId)
      ..writeByte(1)
      ..write(obj.piscinaId)
      ..writeByte(2)
      ..write(obj.obligatorio)
      ..writeByte(3)
      ..write(obj.updatedAt)
      ..writeByte(4)
      ..write(obj.schemaVersion)
      ..writeByte(5)
      ..write(obj.tipoFrecuencia)
      ..writeByte(6)
      ..write(obj.diasSemana)
      ..writeByte(7)
      ..write(obj.intervalo)
      ..writeByte(8)
      ..write(obj.prioridad)
      ..writeByte(9)
      ..write(obj.ultimaEjecucion)
      ..writeByte(10)
      ..write(obj.activo)
      ..writeByte(11)
      ..write(obj.diaDelMes);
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
