// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'task_config_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class TaskConfigModelAdapter extends TypeAdapter<TaskConfigModel> {
  @override
  final int typeId = 21;

  @override
  TaskConfigModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return TaskConfigModel(
      id: fields[0] as int,
      tareaId: fields[1] as int,
      piscinaId: fields[2] as int?,
      tipoFrecuencia: fields[3] as String,
      diasSemana: (fields[4] as List?)?.cast<int>(),
      intervalo: fields[5] as int,
      prioridad: fields[6] as int?,
      activo: fields[7] as bool,
      createdAt: fields[8] as DateTime,
      updatedAt: fields[9] as DateTime,
      schemaVersion: fields[10] as int,
    );
  }

  @override
  void write(BinaryWriter writer, TaskConfigModel obj) {
    writer
      ..writeByte(11)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.tareaId)
      ..writeByte(2)
      ..write(obj.piscinaId)
      ..writeByte(3)
      ..write(obj.tipoFrecuencia)
      ..writeByte(4)
      ..write(obj.diasSemana)
      ..writeByte(5)
      ..write(obj.intervalo)
      ..writeByte(6)
      ..write(obj.prioridad)
      ..writeByte(7)
      ..write(obj.activo)
      ..writeByte(8)
      ..write(obj.createdAt)
      ..writeByte(9)
      ..write(obj.updatedAt)
      ..writeByte(10)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TaskConfigModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
