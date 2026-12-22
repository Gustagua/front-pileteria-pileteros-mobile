// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'medicion_tipo_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class MedicionTipoModelAdapter extends TypeAdapter<MedicionTipoModel> {
  @override
  final typeId = 54;

  @override
  MedicionTipoModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return MedicionTipoModel(
      id: (fields[0] as num).toInt(),
      codigo: fields[1] as String,
      nombre: fields[2] as String,
      unidad: fields[3] as String?,
      tipoValor: fields[4] as String,
      enumValores: (fields[5] as List?)?.cast<String>(),
      valorMin: (fields[6] as num?)?.toDouble(),
      valorMax: (fields[7] as num?)?.toDouble(),
      rangoCriticoBajo: (fields[8] as num?)?.toDouble(),
      rangoWarningBajo: (fields[9] as num?)?.toDouble(),
      rangoIdealMin: (fields[10] as num?)?.toDouble(),
      rangoIdealMax: (fields[11] as num?)?.toDouble(),
      rangoWarningAlto: (fields[12] as num?)?.toDouble(),
      rangoCriticoAlto: (fields[13] as num?)?.toDouble(),
      icono: fields[14] as String?,
      orden: fields[15] == null ? 0 : (fields[15] as num).toInt(),
      activo: fields[16] == null ? true : fields[16] as bool,
      updatedAt: fields[17] as DateTime,
      createdAt: fields[18] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, MedicionTipoModel obj) {
    writer
      ..writeByte(19)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.codigo)
      ..writeByte(2)
      ..write(obj.nombre)
      ..writeByte(3)
      ..write(obj.unidad)
      ..writeByte(4)
      ..write(obj.tipoValor)
      ..writeByte(5)
      ..write(obj.enumValores)
      ..writeByte(6)
      ..write(obj.valorMin)
      ..writeByte(7)
      ..write(obj.valorMax)
      ..writeByte(8)
      ..write(obj.rangoCriticoBajo)
      ..writeByte(9)
      ..write(obj.rangoWarningBajo)
      ..writeByte(10)
      ..write(obj.rangoIdealMin)
      ..writeByte(11)
      ..write(obj.rangoIdealMax)
      ..writeByte(12)
      ..write(obj.rangoWarningAlto)
      ..writeByte(13)
      ..write(obj.rangoCriticoAlto)
      ..writeByte(14)
      ..write(obj.icono)
      ..writeByte(15)
      ..write(obj.orden)
      ..writeByte(16)
      ..write(obj.activo)
      ..writeByte(17)
      ..write(obj.updatedAt)
      ..writeByte(18)
      ..write(obj.createdAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MedicionTipoModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
