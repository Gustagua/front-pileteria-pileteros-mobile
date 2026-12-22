// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'marca_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class MarcaModelAdapter extends TypeAdapter<MarcaModel> {
  @override
  final typeId = 7;

  @override
  MarcaModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return MarcaModel(
      id: (fields[0] as num).toInt(),
      nombre: fields[1] as String,
      descripcion: fields[2] as String?,
      logoUrl: fields[3] as String?,
      activo: fields[4] == null ? true : fields[4] as bool,
      updatedAt: fields[5] as DateTime,
      schemaVersion: fields[6] == null ? 1 : (fields[6] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, MarcaModel obj) {
    writer
      ..writeByte(7)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.nombre)
      ..writeByte(2)
      ..write(obj.descripcion)
      ..writeByte(3)
      ..write(obj.logoUrl)
      ..writeByte(4)
      ..write(obj.activo)
      ..writeByte(5)
      ..write(obj.updatedAt)
      ..writeByte(6)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MarcaModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
