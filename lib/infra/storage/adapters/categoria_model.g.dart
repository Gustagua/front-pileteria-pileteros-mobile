// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'categoria_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class CategoriaModelAdapter extends TypeAdapter<CategoriaModel> {
  @override
  final typeId = 6;

  @override
  CategoriaModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return CategoriaModel(
      id: (fields[0] as num).toInt(),
      nombre: fields[1] as String,
      descripcion: fields[2] as String?,
      categoriaPadreId: (fields[3] as num?)?.toInt(),
      orden: fields[4] == null ? 0 : (fields[4] as num).toInt(),
      activo: fields[5] == null ? true : fields[5] as bool,
      updatedAt: fields[6] as DateTime,
      schemaVersion: fields[7] == null ? 1 : (fields[7] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, CategoriaModel obj) {
    writer
      ..writeByte(8)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.nombre)
      ..writeByte(2)
      ..write(obj.descripcion)
      ..writeByte(3)
      ..write(obj.categoriaPadreId)
      ..writeByte(4)
      ..write(obj.orden)
      ..writeByte(5)
      ..write(obj.activo)
      ..writeByte(6)
      ..write(obj.updatedAt)
      ..writeByte(7)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CategoriaModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
