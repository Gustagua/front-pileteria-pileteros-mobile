import 'package:hive_ce/hive.dart';

import 'hive_model_contract.dart';

part 'user_preferences_model.g.dart';

/// Tema de la aplicación.
@HiveType(typeId: 35)
enum AppThemeMode {
  @HiveField(0)
  system,

  @HiveField(1)
  light,

  @HiveField(2)
  dark,

  @HiveField(3)
  highContrastLight,

  @HiveField(4)
  highContrastDark,
}

/// Modelo Hive para preferencias del usuario.
@HiveType(typeId: 34)
class UserPreferencesModel extends HiveObject with LocalOnlyModel, SyncableModel {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final AppThemeMode themeMode;

  @HiveField(2)
  final bool notificationsEnabled;

  @HiveField(3)
  final bool autoSyncEnabled;

  @HiveField(4)
  final int autoSyncIntervalMinutes;

  @HiveField(5)
  final bool wifiOnlySync;

  @HiveField(6)
  final String? defaultCuentaId;

  @HiveField(7)
  final bool showCompletedTasks;

  @HiveField(8)
  final bool vibrationEnabled;

  @HiveField(9)
  final String locale;

  @HiveField(10)
  @override
  final DateTime updatedAt;

  @HiveField(11)
  @override
  final int schemaVersion;

  UserPreferencesModel({
    required this.id,
    this.themeMode = AppThemeMode.system,
    this.notificationsEnabled = true,
    this.autoSyncEnabled = true,
    this.autoSyncIntervalMinutes = 30,
    this.wifiOnlySync = false,
    this.defaultCuentaId,
    this.showCompletedTasks = true,
    this.vibrationEnabled = true,
    this.locale = 'es',
    required this.updatedAt,
    this.schemaVersion = 1,
  });

  /// Crea una copia con campos actualizados.
  UserPreferencesModel copyWith({
    String? id,
    AppThemeMode? themeMode,
    bool? notificationsEnabled,
    bool? autoSyncEnabled,
    int? autoSyncIntervalMinutes,
    bool? wifiOnlySync,
    String? defaultCuentaId,
    bool? showCompletedTasks,
    bool? vibrationEnabled,
    String? locale,
    DateTime? updatedAt,
    int? schemaVersion,
  }) {
    return UserPreferencesModel(
      id: id ?? this.id,
      themeMode: themeMode ?? this.themeMode,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      autoSyncIntervalMinutes: autoSyncIntervalMinutes ?? this.autoSyncIntervalMinutes,
      wifiOnlySync: wifiOnlySync ?? this.wifiOnlySync,
      defaultCuentaId: defaultCuentaId ?? this.defaultCuentaId,
      showCompletedTasks: showCompletedTasks ?? this.showCompletedTasks,
      vibrationEnabled: vibrationEnabled ?? this.vibrationEnabled,
      locale: locale ?? this.locale,
      updatedAt: updatedAt ?? DateTime.now(),
      schemaVersion: schemaVersion ?? this.schemaVersion,
    );
  }

  /// Preferencias por defecto.
  static UserPreferencesModel get defaults => UserPreferencesModel(
    id: 'default',
    updatedAt: DateTime.now(),
  );
}
