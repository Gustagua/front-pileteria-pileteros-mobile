// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'unidad_medida_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class UnidadMedidaModelAdapter extends TypeAdapter<UnidadMedidaModel> {
  @override
  final typeId = 8;

  @override
  UnidadMedidaModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return UnidadMedidaModel(
      id: (fields[0] as num).toInt(),
      nombre: fields[1] as String,
      abreviatura: fields[2] as String,
      tipo: fields[3] as String?,
      activo: fields[4] == null ? true : fields[4] as bool,
      updatedAt: fields[5] as DateTime,
      schemaVersion: fields[6] == null ? 1 : (fields[6] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, UnidadMedidaModel obj) {
    writer
      ..writeByte(7)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.nombre)
      ..writeByte(2)
      ..write(obj.abreviatura)
      ..writeByte(3)
      ..write(obj.tipo)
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
      other is UnidadMedidaModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
