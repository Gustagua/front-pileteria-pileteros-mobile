import 'package:hive_ce/hive.dart';

/// Entrada de log persistida en Hive.
///
/// Source `'main'` es el isolate principal de la app. `'worker'` era el
/// isolate de la tarea de fondo (retirada en SYNC-40, mobile#44): solo queda en
/// logs viejos. `runId` agrupa los logs de una corrida.
class LogEntry {
  LogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
    this.contextJson,
    required this.source,
    required this.runId,
  });

  final DateTime timestamp;
  final String level;
  final String tag;
  final String message;
  final String? contextJson;
  final String source;
  final String runId;

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'level': level,
        'tag': tag,
        'message': message,
        if (contextJson != null) 'context': contextJson,
        'source': source,
        'run_id': runId,
      };
}

class LogEntryAdapter extends TypeAdapter<LogEntry> {
  @override
  final int typeId = 71;

  @override
  LogEntry read(BinaryReader reader) {
    final fieldsCount = reader.readByte();
    final fields = <int, dynamic>{
      for (var i = 0; i < fieldsCount; i++) reader.readByte(): reader.read(),
    };
    return LogEntry(
      timestamp: fields[0] as DateTime,
      level: fields[1] as String,
      tag: fields[2] as String,
      message: fields[3] as String,
      contextJson: fields[4] as String?,
      source: fields[5] as String,
      runId: fields[6] as String,
    );
  }

  @override
  void write(BinaryWriter writer, LogEntry obj) {
    writer
      ..writeByte(7)
      ..writeByte(0)
      ..write(obj.timestamp)
      ..writeByte(1)
      ..write(obj.level)
      ..writeByte(2)
      ..write(obj.tag)
      ..writeByte(3)
      ..write(obj.message)
      ..writeByte(4)
      ..write(obj.contextJson)
      ..writeByte(5)
      ..write(obj.source)
      ..writeByte(6)
      ..write(obj.runId);
  }
}
