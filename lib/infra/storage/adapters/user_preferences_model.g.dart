// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'user_preferences_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class UserPreferencesModelAdapter extends TypeAdapter<UserPreferencesModel> {
  @override
  final int typeId = 34;

  @override
  UserPreferencesModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return UserPreferencesModel(
      id: fields[0] as String,
      themeMode: fields[1] as AppThemeMode,
      notificationsEnabled: fields[2] as bool,
      autoSyncEnabled: fields[3] as bool,
      autoSyncIntervalMinutes: fields[4] as int,
      wifiOnlySync: fields[5] as bool,
      defaultCuentaId: fields[6] as String?,
      showCompletedTasks: fields[7] as bool,
      vibrationEnabled: fields[8] as bool,
      locale: fields[9] as String,
      updatedAt: fields[10] as DateTime,
      schemaVersion: fields[11] as int,
    );
  }

  @override
  void write(BinaryWriter writer, UserPreferencesModel obj) {
    writer
      ..writeByte(12)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.themeMode)
      ..writeByte(2)
      ..write(obj.notificationsEnabled)
      ..writeByte(3)
      ..write(obj.autoSyncEnabled)
      ..writeByte(4)
      ..write(obj.autoSyncIntervalMinutes)
      ..writeByte(5)
      ..write(obj.wifiOnlySync)
      ..writeByte(6)
      ..write(obj.defaultCuentaId)
      ..writeByte(7)
      ..write(obj.showCompletedTasks)
      ..writeByte(8)
      ..write(obj.vibrationEnabled)
      ..writeByte(9)
      ..write(obj.locale)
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
      other is UserPreferencesModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class AppThemeModeAdapter extends TypeAdapter<AppThemeMode> {
  @override
  final int typeId = 35;

  @override
  AppThemeMode read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return AppThemeMode.system;
      case 1:
        return AppThemeMode.light;
      case 2:
        return AppThemeMode.dark;
      case 3:
        return AppThemeMode.highContrastLight;
      case 4:
        return AppThemeMode.highContrastDark;
      default:
        return AppThemeMode.system;
    }
  }

  @override
  void write(BinaryWriter writer, AppThemeMode obj) {
    switch (obj) {
      case AppThemeMode.system:
        writer.writeByte(0);
        break;
      case AppThemeMode.light:
        writer.writeByte(1);
        break;
      case AppThemeMode.dark:
        writer.writeByte(2);
        break;
      case AppThemeMode.highContrastLight:
        writer.writeByte(3);
        break;
      case AppThemeMode.highContrastDark:
        writer.writeByte(4);
        break;
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppThemeModeAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
