/// Identificadores de tareas de WorkManager.
///
/// Centraliza los IDs para evitar duplicados y facilitar mantenimiento.
/// 
/// IMPORTANTE: En iOS, estos identificadores deben coincidir con los
/// declarados en Info.plist bajo BGTaskSchedulerPermittedIdentifiers.
class WorkmanagerIds {
  WorkmanagerIds._();

  /// Task identifier para upload de reportes.
  /// Debe coincidir con Info.plist: com.gustagua.gpg.reportUpload
  static const String reportUploadTask = 'com.gustagua.gpg.reportUpload';

  /// Task identifier para sync de catálogos.
  static const String catalogSyncTask = 'com.gustagua.gpg.catalogSync';

  /// Task identifier para limpieza de drafts antiguos.
  /// Debe coincidir con Info.plist: com.gustagua.gpg.draftCleanup
  static const String draftCleanupTask = 'com.gustagua.gpg.draftCleanup';

  /// Task identifier para sync de notificaciones in-app.
  /// Debe coincidir con Info.plist: com.gustagua.gpg.notificationSync
  static const String notificationSyncTask = 'com.gustagua.gpg.notificationSync';

  /// Unique identifier para el primer upload después de unlock.
  static const String initialUpload = 'com.gustagua.gpg.initialUpload';

  /// Unique identifier para sync periódico de catálogos.
  static const String periodicCatalogSync = 'com.gustagua.gpg.periodicCatalogSync';

  /// Unique identifier para limpieza periódica de drafts.
  static const String periodicDraftCleanup = 'com.gustagua.gpg.periodicDraftCleanup';

  /// Unique identifier para sync periódico de notificaciones.
  static const String periodicNotificationSync = 'com.gustagua.gpg.periodicNotificationSync';
}
