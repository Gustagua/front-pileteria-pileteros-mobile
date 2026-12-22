// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'piscina_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class PiscinaModelAdapter extends TypeAdapter<PiscinaModel> {
  @override
  final typeId = 1;

  @override
  PiscinaModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return PiscinaModel(
      id: (fields[0] as num).toInt(),
      cuentaId: fields[1] as String,
      nombre: fields[2] as String,
      ubicacion: fields[3] as String?,
      litros: (fields[4] as num?)?.toInt(),
      superficieM2: (fields[5] as num?)?.toInt(),
      descripcion: fields[6] as String?,
      activo: fields[7] == null ? true : fields[7] as bool,
      updatedAt: fields[8] as DateTime,
      createdAt: fields[9] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, PiscinaModel obj) {
    writer
      ..writeByte(10)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.cuentaId)
      ..writeByte(2)
      ..write(obj.nombre)
      ..writeByte(3)
      ..write(obj.ubicacion)
      ..writeByte(4)
      ..write(obj.litros)
      ..writeByte(5)
      ..write(obj.superficieM2)
      ..writeByte(6)
      ..write(obj.descripcion)
      ..writeByte(7)
      ..write(obj.activo)
      ..writeByte(8)
      ..write(obj.updatedAt)
      ..writeByte(9)
      ..write(obj.createdAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PiscinaModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
