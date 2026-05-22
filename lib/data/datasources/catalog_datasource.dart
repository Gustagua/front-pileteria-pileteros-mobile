import 'package:gustagua_core/gustagua_core.dart';

/// DataSource remoto para catálogos (Supabase).
///
/// Maneja la comunicación con el servidor para obtener datos de catálogos.
abstract interface class CatalogRemoteDataSource {
  // ══════════════════════════════════════════════════════════════════════════
  // CUENTAS (Hoteles/Clientes asignados)
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene cuentas/hoteles asignados al piletero.
  Future<List<Cuenta>> fetchCuentas(String userId);

  // ══════════════════════════════════════════════════════════════════════════
  // PISCINAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene piscinas asignadas al piletero.
  Future<List<Piscina>> fetchPiscinas(String userId);

  /// Obtiene piscina por ID.
  Future<Piscina?> fetchPiscinaById(String id);

  /// Obtiene todas las propiedades.
  Future<List<Propiedad>> fetchPropiedades();

  /// Obtiene propiedades de una piscina.
  Future<List<PropiedadPiscina>> fetchPropiedadesByPiscina(String piscinaId);

  /// Obtiene todas las relaciones propiedad-piscina (bulk).
  Future<List<PropiedadPiscina>> fetchAllPropiedadesPiscina();

  /// Obtiene todas las tareas.
  Future<List<Tarea>> fetchTareas();

  /// Obtiene tareas de una piscina (incluye campos de scheduling).
  Future<List<TareaPiscina>> fetchTareasByPiscina(String piscinaId);

  /// Obtiene todas las relaciones tarea-piscina (bulk).
  Future<List<TareaPiscina>> fetchAllTareasPiscina();

  /// Obtiene marcas activas.
  Future<List<Marca>> fetchMarcas();

  /// Obtiene items activos.
  Future<List<Item>> fetchItems();

  /// Obtiene unidades de medida activas.
  Future<List<UnidadMedida>> fetchUnidades();

  // ══════════════════════════════════════════════════════════════════════════
  // MEDICIONES
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todos los tipos de medición.
  Future<List<MedicionTipo>> fetchMedicionTipos();

  /// Obtiene relaciones propiedad-medición.
  Future<List<PropiedadMedicion>> fetchPropiedadMediciones();

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene cambios de un catálogo desde una fecha (delta sync).
  Future<List<SyncChange>> fetchChanges(String catalog, DateTime since);

  /// Obtiene la versión actual de un catálogo.
  Future<CatalogVersion?> fetchCatalogVersion(String catalog);
}

/// DataSource local para catálogos (Hive).
///
/// Maneja el almacenamiento local de catálogos cacheados.
abstract interface class CatalogLocalDataSource {
  // ══════════════════════════════════════════════════════════════════════════
  // CUENTAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda cuentas/hoteles en caché.
  Future<void> saveCuentas(List<Cuenta> cuentas);

  /// Obtiene cuentas del caché.
  Future<List<Cuenta>> getCuentas();

  /// Obtiene una cuenta por ID.
  Future<Cuenta?> getCuentaById(String id);

  // ══════════════════════════════════════════════════════════════════════════
  // PISCINAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda piscinas en caché.
  Future<void> savePiscinas(List<Piscina> piscinas);

  /// Obtiene piscinas del caché.
  Future<List<Piscina>> getPiscinas();

  /// Obtiene piscina por ID del caché.
  Future<Piscina?> getPiscinaById(String id);

  /// Guarda propiedades en caché.
  Future<void> savePropiedades(List<Propiedad> propiedades);

  /// Obtiene propiedades del caché.
  Future<List<Propiedad>> getPropiedades();

  /// Guarda relaciones propiedad-piscina.
  Future<void> savePropiedadesPiscina(List<PropiedadPiscina> items);

  /// Obtiene propiedades de una piscina del caché.
  Future<List<PropiedadPiscina>> getPropiedadesByPiscina(String piscinaId);

  /// Guarda tareas en caché.
  Future<void> saveTareas(List<Tarea> tareas);

  /// Obtiene tareas del caché.
  Future<List<Tarea>> getTareas();

  /// Guarda relaciones tarea-piscina.
  Future<void> saveTareasPiscina(List<TareaPiscina> items);

  /// Obtiene tareas de una piscina del caché (incluye campos de scheduling).
  Future<List<TareaPiscina>> getTareasByPiscina(String piscinaId);

  /// Guarda marcas en caché.
  Future<void> saveMarcas(List<Marca> marcas);

  /// Obtiene marcas del caché.
  Future<List<Marca>> getMarcas();

  /// Guarda items en caché.
  Future<void> saveItems(List<Item> items);

  /// Obtiene items del caché.
  Future<List<Item>> getItems();

  /// Guarda unidades de medida en caché.
  Future<void> saveUnidades(List<UnidadMedida> unidades);

  /// Obtiene unidades de medida del caché.
  Future<List<UnidadMedida>> getUnidades();

  // ══════════════════════════════════════════════════════════════════════════
  // MEDICIONES
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda tipos de medición en caché.
  Future<void> saveMedicionTipos(List<MedicionTipo> tipos);

  /// Obtiene tipos de medición del caché.
  Future<List<MedicionTipo>> getMedicionTipos();

  /// Obtiene un tipo de medición por ID.
  Future<MedicionTipo?> getMedicionTipoById(int id);

  /// Guarda relaciones propiedad-medición.
  Future<void> savePropiedadMediciones(List<PropiedadMedicion> items);

  /// Obtiene relaciones propiedad-medición.
  Future<List<PropiedadMedicion>> getPropiedadMediciones();

  /// Obtiene tipos de medición habilitados para una piscina.
  ///
  /// Considera las propiedades asignadas y las mediciones que habilitan.
  Future<List<MedicionTipo>> getMedicionesByPiscina(String piscinaId);

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda fecha de última sincronización de un catálogo.
  Future<void> setLastSyncDate(String catalog, DateTime date);

  /// Obtiene fecha de última sincronización de un catálogo.
  Future<DateTime?> getLastSyncDate(String catalog);

  /// Guarda versión local de un catálogo.
  Future<void> setLocalVersion(String catalog, int version);

  /// Obtiene versión local de un catálogo.
  Future<int> getLocalVersion(String catalog);

  /// Limpia el caché de un catálogo específico.
  Future<void> clearCatalog(String catalog);

  // ══════════════════════════════════════════════════════════════════════════
  // DELTA DELETES (para tablas de relación y catálogos simples)
  // ══════════════════════════════════════════════════════════════════════════

  /// Elimina una relación propiedad-piscina (PK compuesta).
  Future<void> deletePropiedadPiscina({
    required int piscinaId,
    required int propiedadId,
  });

  /// Elimina una relación tarea-piscina (clave lógica piscina+tarea).
  Future<void> deleteTareaPiscina({
    required int piscinaId,
    required int tareaId,
  });

  /// Elimina un tipo de medición.
  Future<void> deleteMedicionTipo(int id);

  /// Elimina una relación propiedad-medición (PK compuesta).
  Future<void> deletePropiedadMedicion({
    required int propiedadId,
    required int medicionTipoId,
  });

  /// Elimina una marca.
  Future<void> deleteMarca(int id);

  /// Elimina un item/producto.
  Future<void> deleteItem(int id);

  /// Elimina una unidad de medida.
  Future<void> deleteUnidad(int id);

  /// Limpia todo el caché de catálogos.
  Future<void> clearAll();

  // ══════════════════════════════════════════════════════════════════════════
  // ESTADO LOCAL
  // ══════════════════════════════════════════════════════════════════════════

  /// True si el caché local tiene al menos cuentas y piscinas guardadas.
  /// Usado para decidir offline-first vs sync bloqueante.
  Future<bool> hasMinimalCatalog();
}
