// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'propiedad_piscina_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class PropiedadPiscinaModelAdapter extends TypeAdapter<PropiedadPiscinaModel> {
  @override
  final typeId = 22;

  @override
  PropiedadPiscinaModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return PropiedadPiscinaModel(
      propiedadId: (fields[0] as num).toInt(),
      piscinaId: (fields[1] as num).toInt(),
      metadata: fields[2] == null
          ? const {}
          : (fields[2] as Map).cast<String, dynamic>(),
      updatedAt: fields[3] as DateTime,
      schemaVersion: fields[4] == null ? 1 : (fields[4] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, PropiedadPiscinaModel obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.propiedadId)
      ..writeByte(1)
      ..write(obj.piscinaId)
      ..writeByte(2)
      ..write(obj.metadata)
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
      other is PropiedadPiscinaModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
