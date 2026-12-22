// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'report_detail_cache_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class ReportDetailCacheModelAdapter
    extends TypeAdapter<ReportDetailCacheModel> {
  @override
  final typeId = 40;

  @override
  ReportDetailCacheModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return ReportDetailCacheModel(
      reporteId: fields[0] as String,
      piscinaId: fields[1] as String,
      piscinaNombre: fields[2] as String,
      cuentaId: fields[3] as String,
      cuentaNombre: fields[4] as String,
      fechaVisita: fields[5] as DateTime,
      pileteroNombre: fields[6] as String?,
      observacionGeneral: fields[7] as String?,
      propiedades: fields[8] == null
          ? const []
          : (fields[8] as List).cast<CachedPropiedadItem>(),
      tareas: fields[9] == null
          ? const []
          : (fields[9] as List).cast<CachedTareaItem>(),
      productos: fields[10] == null
          ? const []
          : (fields[10] as List).cast<CachedProductoItem>(),
      fotosUrls: fields[11] == null
          ? const []
          : (fields[11] as List).cast<String>(),
      estado: fields[12] as String?,
      cachedAt: fields[13] as DateTime,
      expiresAt: fields[14] as DateTime?,
      schemaVersion: fields[15] == null ? 1 : (fields[15] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, ReportDetailCacheModel obj) {
    writer
      ..writeByte(16)
      ..writeByte(0)
      ..write(obj.reporteId)
      ..writeByte(1)
      ..write(obj.piscinaId)
      ..writeByte(2)
      ..write(obj.piscinaNombre)
      ..writeByte(3)
      ..write(obj.cuentaId)
      ..writeByte(4)
      ..write(obj.cuentaNombre)
      ..writeByte(5)
      ..write(obj.fechaVisita)
      ..writeByte(6)
      ..write(obj.pileteroNombre)
      ..writeByte(7)
      ..write(obj.observacionGeneral)
      ..writeByte(8)
      ..write(obj.propiedades)
      ..writeByte(9)
      ..write(obj.tareas)
      ..writeByte(10)
      ..write(obj.productos)
      ..writeByte(11)
      ..write(obj.fotosUrls)
      ..writeByte(12)
      ..write(obj.estado)
      ..writeByte(13)
      ..write(obj.cachedAt)
      ..writeByte(14)
      ..write(obj.expiresAt)
      ..writeByte(15)
      ..write(obj.schemaVersion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReportDetailCacheModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class CachedPropiedadItemAdapter extends TypeAdapter<CachedPropiedadItem> {
  @override
  final typeId = 41;

  @override
  CachedPropiedadItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return CachedPropiedadItem(
      nombre: fields[0] as String,
      valor: (fields[1] as num?)?.toDouble(),
      unidad: fields[2] as String?,
      observacion: fields[3] as String?,
      enRango: fields[4] == null ? true : fields[4] as bool,
    );
  }

  @override
  void write(BinaryWriter writer, CachedPropiedadItem obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.nombre)
      ..writeByte(1)
      ..write(obj.valor)
      ..writeByte(2)
      ..write(obj.unidad)
      ..writeByte(3)
      ..write(obj.observacion)
      ..writeByte(4)
      ..write(obj.enRango);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CachedPropiedadItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class CachedTareaItemAdapter extends TypeAdapter<CachedTareaItem> {
  @override
  final typeId = 42;

  @override
  CachedTareaItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return CachedTareaItem(
      nombre: fields[0] as String,
      completada: fields[1] as bool,
      valor: (fields[2] as num?)?.toDouble(),
      observacion: fields[3] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, CachedTareaItem obj) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(obj.nombre)
      ..writeByte(1)
      ..write(obj.completada)
      ..writeByte(2)
      ..write(obj.valor)
      ..writeByte(3)
      ..write(obj.observacion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CachedTareaItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class CachedProductoItemAdapter extends TypeAdapter<CachedProductoItem> {
  @override
  final typeId = 43;

  @override
  CachedProductoItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return CachedProductoItem(
      nombre: fields[0] as String,
      cantidad: (fields[1] as num).toDouble(),
      unidad: fields[2] as String?,
      observacion: fields[3] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, CachedProductoItem obj) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(obj.nombre)
      ..writeByte(1)
      ..write(obj.cantidad)
      ..writeByte(2)
      ..write(obj.unidad)
      ..writeByte(3)
      ..write(obj.observacion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CachedProductoItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
