import 'package:gustagua_core/gustagua_core.dart';

import 'catalog_changes_page.dart';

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

  /// Lee una página de cambios de catálogos con el cursor del servidor
  /// (`pileteria.get_catalog_changes`). Sin [cursor] (primera vez o «forzar»)
  /// el servidor responde «bajá todo» y trae desde dónde seguir.
  ///
  /// **Nunca devuelve una lista vacía para tapar un error**: la red, la sesión
  /// o una respuesta ilegible se lanzan, para que quien llama no avance el
  /// cursor (D-23).
  Future<CatalogChangesPage> fetchCatalogChangesPage({
    String? cursor,
    int limit = 500,
  });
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

  /// Elimina una cuenta (hotel).
  Future<void> deleteCuenta(String id);

  /// Elimina una piscina y sus relaciones con propiedades y tareas.
  Future<void> deletePiscina(int id);

  /// Elimina una propiedad.
  Future<void> deletePropiedad(int id);

  /// Elimina una tarea.
  Future<void> deleteTarea(int id);

  /// Limpia todo el caché de catálogos y los metadatos de la bajada
  /// (cursor y dueño).
  Future<void> clearAll();

  // ══════════════════════════════════════════════════════════════════════════
  // BAJADA CON CURSOR DEL SERVIDOR (SYNC-28)
  // ══════════════════════════════════════════════════════════════════════════

  /// Cursor del servidor y dueño de lo que hay guardado. Vacíos si nunca
  /// bajó, o si el dato es de una versión vieja de la app.
  Future<CatalogSyncMeta> getSyncMeta();

  /// Guarda el cursor y el dueño juntos. `cursor: null` deja al teléfono sin
  /// cursor: la próxima bajada será completa.
  Future<void> setSyncMeta({String? cursor, String? ownerId});

  /// Reemplaza los catálogos que trae [snapshot] por su contenido. Se llama
  /// con todo ya descargado: lo que no está en el snapshot se borra recién
  /// ahora, **después** de guardar lo nuevo, así no hay un instante sin
  /// catálogo. Los catálogos que el snapshot no trae (`null`) no se tocan.
  Future<void> replaceCatalogs(CatalogSnapshot snapshot);

  // ══════════════════════════════════════════════════════════════════════════
  // ESTADO LOCAL
  // ══════════════════════════════════════════════════════════════════════════

  /// True si el caché local tiene al menos cuentas y piscinas guardadas.
  /// Usado para decidir offline-first vs sync bloqueante.
  Future<bool> hasMinimalCatalog();
}

/// Qué guarda el teléfono de la bajada: hasta dónde leyó el servidor y de quién
/// es lo que hay guardado.
class CatalogSyncMeta {
  const CatalogSyncMeta({this.cursor, this.ownerId});

  /// Cursor del servidor (texto opaco), o `null` si hay que bajar todo.
  final String? cursor;

  /// Usuario al que pertenece lo guardado, o `null` si no se sabe (datos de
  /// una versión anterior de la app).
  final String? ownerId;
}

/// Catálogos ya descargados, en memoria, listos para reemplazar los locales.
/// Un campo `null` es un catálogo que no se descargó (no se toca).
class CatalogSnapshot {
  const CatalogSnapshot({
    this.cuentas,
    this.piscinas,
    this.propiedades,
    this.propiedadesPiscina,
    this.tareas,
    this.tareasPiscina,
    this.marcas,
    this.items,
    this.unidades,
    this.medicionTipos,
    this.propiedadMediciones,
  });

  final List<Cuenta>? cuentas;
  final List<Piscina>? piscinas;
  final List<Propiedad>? propiedades;
  final List<PropiedadPiscina>? propiedadesPiscina;
  final List<Tarea>? tareas;
  final List<TareaPiscina>? tareasPiscina;
  final List<Marca>? marcas;
  final List<Item>? items;
  final List<UnidadMedida>? unidades;
  final List<MedicionTipo>? medicionTipos;
  final List<PropiedadMedicion>? propiedadMediciones;
}
