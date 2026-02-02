/// Constantes de la aplicación GPGustagua.
///
/// Valores inmutables usados en toda la app.
class AppConstants {
  const AppConstants._();

  // ════════════════════════════════════════════════════════════════════════
  // RANGOS DE MEDICIONES
  // ════════════════════════════════════════════════════════════════════════

  /// Rango válido para pH (6.8 - 7.6 ideal piscina)
  static const double phMin = 0.0;
  static const double phMax = 14.0;
  static const double phIdealMin = 6.8;
  static const double phIdealMax = 7.6;

  /// Rango válido para cloro libre (1.0 - 3.0 ppm ideal)
  static const double chlorineMin = 0.0;
  static const double chlorineMax = 10.0;
  static const double chlorineIdealMin = 1.0;
  static const double chlorineIdealMax = 3.0;

  /// Rango válido para temperatura (°C)
  static const double temperatureMin = 0.0;
  static const double temperatureMax = 50.0;

  // ════════════════════════════════════════════════════════════════════════
  // CATÁLOGOS
  // ════════════════════════════════════════════════════════════════════════

  /// Nombres de catálogos para sync
  static const String catalogPiscinas = 'piscinas';
  static const String catalogPropiedades = 'propiedades';
  static const String catalogTareas = 'tareas';
  static const String catalogMarcas = 'marcas';
  static const String catalogItems = 'items';
  static const String catalogTaskConfigs = 'task_configs';

  /// Lista de todos los catálogos
  static const List<String> allCatalogs = [
    catalogPiscinas,
    catalogPropiedades,
    catalogTareas,
    catalogMarcas,
    catalogItems,
    catalogTaskConfigs,
  ];

  // ════════════════════════════════════════════════════════════════════════
  // KEYS
  // ════════════════════════════════════════════════════════════════════════

  /// Key para último sync timestamp en settings
  static const String lastSyncKey = 'last_sync_timestamp';

  /// Key para user ID en settings
  static const String currentUserKey = 'current_user_id';

  /// Prefijo para IDs locales generados
  static const String localIdPrefix = 'local_';
}
