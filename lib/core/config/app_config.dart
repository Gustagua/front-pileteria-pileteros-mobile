/// Configuración de la aplicación GPG Mobile.
///
/// Valores que pueden cambiar entre environments pero no en runtime.
class AppConfig {
  const AppConfig._();

  /// Nombre de la app para logs y analytics
  static const String appName = 'GPG Mobile';

  /// Versión mínima de catálogos requerida para operar
  static const int minCatalogVersion = 1;

  // ════════════════════════════════════════════════════════════════════════
  // SYNC & QUEUE
  // ════════════════════════════════════════════════════════════════════════

  /// Intervalo para delta sync de catálogos (6 horas)
  static const Duration catalogSyncInterval = Duration(hours: 6);

  /// Tiempo máximo de espera para operaciones de red
  static const Duration networkTimeout = Duration(seconds: 30);

  /// Reintentos máximos para upload de reportes
  static const int maxUploadRetries = 5;

  /// Base para backoff exponencial (en segundos)
  static const int backoffBaseSeconds = 2;

  // ════════════════════════════════════════════════════════════════════════
  // STORAGE
  // ════════════════════════════════════════════════════════════════════════

  /// Nombres de cajas Hive
  static const String catalogBoxName = 'catalogs';
  static const String queueBoxName = 'upload_queue';
  static const String draftsBoxName = 'drafts';
  static const String settingsBoxName = 'settings';

  /// TTL para drafts (días sin modificar antes de auto-eliminar)
  static const int draftTtlDays = 30;

  // ════════════════════════════════════════════════════════════════════════
  // REPORTES
  // ════════════════════════════════════════════════════════════════════════

  /// Máximo de imágenes por reporte
  static const int maxImagesPerReport = 10;

  /// Tamaño máximo de imagen comprimida (KB)
  static const int maxImageSizeKb = 500;

  /// Calidad de compresión JPEG (0-100)
  static const int imageCompressionQuality = 80;
}
