/// Nombres de los boxes de Hive que la app abre hoy.
///
/// Los boxes de las colas viejas (`report_queue_box`, `report_queue_modular_box`,
/// `visita_queue_box`, `add_product_queue_box`, `stock_usage_queue_box`,
/// `notification_retry_queue_box` y `signed_queue`) y el de credenciales del
/// worker (`worker_auth`) ya no se abren ni se leen (SYNC-40, mobile#44): la
/// cola es una sola, la del motor de sincronización (`syncJobs`).
abstract class HiveBoxes {
  /// Borradores de reportes.
  static const drafts = 'report_drafts_box';

  /// Cola única del motor de sincronización (SyncJob como JSON).
  static const syncJobs = 'sync_jobs_box';

  /// Marcas de cada reporte (`report_<id>`, `report_enqueued_<id>`, ...).
  static const mappings = 'mappings';

  /// Ajustes locales y avisos persistentes.
  static const settings = 'settings_box';

  /// Marcas «dado de baja» de lo que el servidor sacó y todavía usa un
  /// borrador o un envío (mobile#146).
  static const retired = 'catalog_retired_box';

  /// Estado de la visita activa (caché de la UI sin conexión).
  static const visitaState = 'visita_state_box';
}
