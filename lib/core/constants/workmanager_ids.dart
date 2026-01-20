/// Identificadores de tareas de WorkManager.
///
/// Centraliza los IDs para evitar duplicados y facilitar mantenimiento.
class WorkmanagerIds {
  WorkmanagerIds._();

  /// Task identifier para upload de reportes.
  static const String reportUploadTask = 'gpg_report_upload_task';

  /// Task identifier para sync de catálogos.
  static const String catalogSyncTask = 'gpg_catalog_sync_task';

  /// Task identifier para limpieza de drafts antiguos.
  static const String draftCleanupTask = 'gpg_draft_cleanup_task';

  /// Unique identifier para el primer upload después de unlock.
  static const String initialUpload = 'gpg_initial_upload';

  /// Unique identifier para sync periódico de catálogos.
  static const String periodicCatalogSync = 'gpg_periodic_catalog_sync';

  /// Unique identifier para limpieza periódica de drafts.
  static const String periodicDraftCleanup = 'gpg_periodic_draft_cleanup';
}
