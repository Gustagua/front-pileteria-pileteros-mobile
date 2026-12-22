// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'producto_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class ProductoModelAdapter extends TypeAdapter<ProductoModel> {
  @override
  final typeId = 5;

  @override
  ProductoModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return ProductoModel(
      id: (fields[0] as num).toInt(),
      nombre: fields[1] as String,
      descripcion: fields[2] as String?,
      marcaId: (fields[3] as num?)?.toInt(),
      categoriaId: (fields[4] as num).toInt(),
      unidadMedidaId: (fields[5] as num?)?.toInt(),
      codigo: fields[6] as String?,
      concentracion: (fields[7] as num?)?.toDouble(),
      tipo: fields[8] == null ? 'producto' : fields[8] as String,
      activo: fields[9] == null ? true : fields[9] as bool,
      updatedAt: fields[10] as DateTime,
      schemaVersion: fields[11] == null ? 1 : (fields[11] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, ProductoModel obj) {
    writer
      ..writeByte(12)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.nombre)
      ..writeByte(2)
      ..write(obj.descripcion)
      ..writeByte(3)
      ..write(obj.marcaId)
      ..writeByte(4)
      ..write(obj.categoriaId)
      ..writeByte(5)
      ..write(obj.unidadMedidaId)
      ..writeByte(6)
      ..write(obj.codigo)
      ..writeByte(7)
      ..write(obj.concentracion)
      ..writeByte(8)
      ..write(obj.tipo)
      ..writeByte(9)
      ..write(obj.activo)
      ..writeByte(10)
      ..write(obj.updatedAt)
      ..writeByte(11)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProductoModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
