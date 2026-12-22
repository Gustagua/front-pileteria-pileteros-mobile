// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'report_draft_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class DraftMedicionItemAdapter extends TypeAdapter<DraftMedicionItem> {
  @override
  final typeId = 14;

  @override
  DraftMedicionItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return DraftMedicionItem(
      medicionTipoId: (fields[0] as num).toInt(),
      valorNumerico: (fields[1] as num?)?.toDouble(),
      valorEnum: fields[2] as String?,
      observacion: fields[3] as String?,
      medidoAt: fields[4] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, DraftMedicionItem obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.medicionTipoId)
      ..writeByte(1)
      ..write(obj.valorNumerico)
      ..writeByte(2)
      ..write(obj.valorEnum)
      ..writeByte(3)
      ..write(obj.observacion)
      ..writeByte(4)
      ..write(obj.medidoAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DraftMedicionItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class DraftPropiedadItemAdapter extends TypeAdapter<DraftPropiedadItem> {
  @override
  final typeId = 11;

  @override
  DraftPropiedadItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return DraftPropiedadItem(
      propiedadId: fields[0] as String,
      valor: (fields[1] as num?)?.toDouble(),
      observacion: fields[2] as String?,
      medidoAt: fields[3] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, DraftPropiedadItem obj) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(obj.propiedadId)
      ..writeByte(1)
      ..write(obj.valor)
      ..writeByte(2)
      ..write(obj.observacion)
      ..writeByte(3)
      ..write(obj.medidoAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DraftPropiedadItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class DraftTareaItemAdapter extends TypeAdapter<DraftTareaItem> {
  @override
  final typeId = 12;

  @override
  DraftTareaItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return DraftTareaItem(
      tareaId: fields[0] as String,
      completada: fields[1] == null ? false : fields[1] as bool,
      valor: (fields[2] as num?)?.toDouble(),
      observacion: fields[3] as String?,
      realizadaAt: fields[4] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, DraftTareaItem obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.tareaId)
      ..writeByte(1)
      ..write(obj.completada)
      ..writeByte(2)
      ..write(obj.valor)
      ..writeByte(3)
      ..write(obj.observacion)
      ..writeByte(4)
      ..write(obj.realizadaAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DraftTareaItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class DraftProductoItemAdapter extends TypeAdapter<DraftProductoItem> {
  @override
  final typeId = 13;

  @override
  DraftProductoItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return DraftProductoItem(
      productoId: fields[0] as String,
      cantidad: (fields[1] as num).toDouble(),
      unidadMedidaId: fields[2] as String?,
      observacion: fields[3] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, DraftProductoItem obj) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(obj.productoId)
      ..writeByte(1)
      ..write(obj.cantidad)
      ..writeByte(2)
      ..write(obj.unidadMedidaId)
      ..writeByte(3)
      ..write(obj.observacion);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DraftProductoItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class ReportDraftModelAdapter extends TypeAdapter<ReportDraftModel> {
  @override
  final typeId = 10;

  @override
  ReportDraftModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return ReportDraftModel(
      localId: fields[0] as String,
      piscinaId: fields[1] as String,
      cuentaId: fields[2] as String,
      fechaVisita: fields[3] as DateTime,
      propiedades: fields[4] == null
          ? const []
          : (fields[4] as List).cast<DraftPropiedadItem>(),
      tareas: fields[5] == null
          ? const []
          : (fields[5] as List).cast<DraftTareaItem>(),
      productos: fields[6] == null
          ? const []
          : (fields[6] as List).cast<DraftProductoItem>(),
      observacionGeneral: fields[7] as String?,
      fotosPaths: fields[8] == null
          ? const []
          : (fields[8] as List).cast<String>(),
      status: fields[9] == null ? DraftStatus.empty : fields[9] as DraftStatus,
      createdAt: fields[10] as DateTime,
      updatedAt: fields[11] as DateTime,
      schemaVersion: fields[12] == null ? 2 : (fields[12] as num).toInt(),
      mediciones: fields[13] == null
          ? const []
          : (fields[13] as List).cast<DraftMedicionItem>(),
      estadoPiscina: (fields[14] as num?)?.toInt(),
      marcaId: (fields[15] as num?)?.toInt(),
      ownerId: fields[16] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, ReportDraftModel obj) {
    writer
      ..writeByte(17)
      ..writeByte(0)
      ..write(obj.localId)
      ..writeByte(1)
      ..write(obj.piscinaId)
      ..writeByte(2)
      ..write(obj.cuentaId)
      ..writeByte(3)
      ..write(obj.fechaVisita)
      ..writeByte(4)
      ..write(obj.propiedades)
      ..writeByte(5)
      ..write(obj.tareas)
      ..writeByte(6)
      ..write(obj.productos)
      ..writeByte(7)
      ..write(obj.observacionGeneral)
      ..writeByte(8)
      ..write(obj.fotosPaths)
      ..writeByte(9)
      ..write(obj.status)
      ..writeByte(10)
      ..write(obj.createdAt)
      ..writeByte(11)
      ..write(obj.updatedAt)
      ..writeByte(12)
      ..write(obj.schemaVersion)
      ..writeByte(13)
      ..write(obj.mediciones)
      ..writeByte(14)
      ..write(obj.estadoPiscina)
      ..writeByte(15)
      ..write(obj.marcaId)
      ..writeByte(16)
      ..write(obj.ownerId);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReportDraftModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class DraftStatusAdapter extends TypeAdapter<DraftStatus> {
  @override
  final typeId = 19;

  @override
  DraftStatus read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return DraftStatus.empty;
      case 1:
        return DraftStatus.inProgress;
      case 2:
        return DraftStatus.complete;
      default:
        return DraftStatus.empty;
    }
  }

  @override
  void write(BinaryWriter writer, DraftStatus obj) {
    switch (obj) {
      case DraftStatus.empty:
        writer.writeByte(0);
      case DraftStatus.inProgress:
        writer.writeByte(1);
      case DraftStatus.complete:
        writer.writeByte(2);
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DraftStatusAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
