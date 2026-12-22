// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'worker_profile_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class WorkerProfileModelAdapter extends TypeAdapter<WorkerProfileModel> {
  @override
  final typeId = 3;

  @override
  WorkerProfileModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return WorkerProfileModel(
      id: fields[0] as String,
      nombre: fields[1] as String?,
      apellido: fields[2] as String?,
      email: fields[3] as String?,
      telefono: fields[4] as String?,
      roles: fields[5] == null ? const [] : (fields[5] as List).cast<String>(),
      activo: fields[6] == null ? true : fields[6] as bool,
      updatedAt: fields[7] as DateTime,
      schemaVersion: fields[8] == null ? 1 : (fields[8] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, WorkerProfileModel obj) {
    writer
      ..writeByte(9)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.nombre)
      ..writeByte(2)
      ..write(obj.apellido)
      ..writeByte(3)
      ..write(obj.email)
      ..writeByte(4)
      ..write(obj.telefono)
      ..writeByte(5)
      ..write(obj.roles)
      ..writeByte(6)
      ..write(obj.activo)
      ..writeByte(7)
      ..write(obj.updatedAt)
      ..writeByte(8)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkerProfileModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
