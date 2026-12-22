// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tarea_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class TareaModelAdapter extends TypeAdapter<TareaModel> {
  @override
  final typeId = 2;

  @override
  TareaModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return TareaModel(
      id: (fields[0] as num).toInt(),
      nombre: fields[1] as String,
      descripcion: fields[2] as String?,
      instrucciones: fields[3] as String?,
      orden: fields[4] == null ? 0 : (fields[4] as num).toInt(),
      requiereFoto: fields[5] == null ? false : fields[5] as bool,
      activo: fields[6] == null ? true : fields[6] as bool,
      updatedAt: fields[7] as DateTime,
      createdAt: fields[8] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, TareaModel obj) {
    writer
      ..writeByte(9)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.nombre)
      ..writeByte(2)
      ..write(obj.descripcion)
      ..writeByte(3)
      ..write(obj.instrucciones)
      ..writeByte(4)
      ..write(obj.orden)
      ..writeByte(5)
      ..write(obj.requiereFoto)
      ..writeByte(6)
      ..write(obj.activo)
      ..writeByte(7)
      ..write(obj.updatedAt)
      ..writeByte(8)
      ..write(obj.createdAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TareaModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
