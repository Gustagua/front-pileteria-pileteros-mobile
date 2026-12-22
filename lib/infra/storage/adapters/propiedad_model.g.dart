// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'propiedad_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class PropiedadModelAdapter extends TypeAdapter<PropiedadModel> {
  @override
  final typeId = 4;

  @override
  PropiedadModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return PropiedadModel(
      id: (fields[0] as num).toInt(),
      codigo: fields[1] as String,
      nombre: fields[2] as String,
      descripcion: fields[3] as String?,
      icono: fields[4] as String?,
      activo: fields[5] == null ? true : fields[5] as bool,
      updatedAt: fields[6] as DateTime,
      createdAt: fields[7] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, PropiedadModel obj) {
    writer
      ..writeByte(8)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.codigo)
      ..writeByte(2)
      ..write(obj.nombre)
      ..writeByte(3)
      ..write(obj.descripcion)
      ..writeByte(4)
      ..write(obj.icono)
      ..writeByte(5)
      ..write(obj.activo)
      ..writeByte(6)
      ..write(obj.updatedAt)
      ..writeByte(7)
      ..write(obj.createdAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PropiedadModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
