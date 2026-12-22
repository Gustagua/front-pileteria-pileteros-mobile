// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'user_cuenta_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class UserCuentaModelAdapter extends TypeAdapter<UserCuentaModel> {
  @override
  final typeId = 30;

  @override
  UserCuentaModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return UserCuentaModel(
      id: fields[0] as String,
      userId: fields[1] as String,
      cuentaId: fields[2] as String,
      activo: fields[3] == null ? true : fields[3] as bool,
      updatedAt: fields[4] as DateTime,
      schemaVersion: fields[5] == null ? 1 : (fields[5] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, UserCuentaModel obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.userId)
      ..writeByte(2)
      ..write(obj.cuentaId)
      ..writeByte(3)
      ..write(obj.activo)
      ..writeByte(4)
      ..write(obj.updatedAt)
      ..writeByte(5)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserCuentaModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
