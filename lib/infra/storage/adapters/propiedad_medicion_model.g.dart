// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'propiedad_medicion_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class PropiedadMedicionModelAdapter
    extends TypeAdapter<PropiedadMedicionModel> {
  @override
  final int typeId = 24;

  @override
  PropiedadMedicionModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return PropiedadMedicionModel(
      propiedadId: fields[0] as int,
      medicionTipoId: fields[1] as int,
      obligatoria: fields[2] as bool,
      orden: fields[3] as int,
      rangosOverrideJson: fields[4] as String?,
      updatedAt: fields[5] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, PropiedadMedicionModel obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.propiedadId)
      ..writeByte(1)
      ..write(obj.medicionTipoId)
      ..writeByte(2)
      ..write(obj.obligatoria)
      ..writeByte(3)
      ..write(obj.orden)
      ..writeByte(4)
      ..write(obj.rangosOverrideJson)
      ..writeByte(5)
      ..write(obj.updatedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PropiedadMedicionModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
