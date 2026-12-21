import 'package:gustagua_core/gustagua_core.dart';

import '../core/result.dart';

/// Interfaz para gestión de catálogos (piscinas, propiedades, tareas, etc).
///
/// Los catálogos se sincronizan con delta sync y se cachean localmente.
abstract interface class CatalogRepository {
  // ══════════════════════════════════════════════════════════════════════════
  // CUENTAS (Hoteles/Clientes)
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todas las cuentas/hoteles asignados al piletero actual.
  Future<Result<List<Cuenta>, Failure>> getCuentas();

  /// Obtiene una cuenta por ID.
  Future<Result<Cuenta, Failure>> getCuentaById(String id);

  // ══════════════════════════════════════════════════════════════════════════
  // PISCINAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todas las piscinas asignadas al piletero actual.
  Future<Result<List<Piscina>, Failure>> getPiscinas();

  /// Obtiene una piscina por ID.
  Future<Result<Piscina, Failure>> getPiscinaById(String id);

  // ══════════════════════════════════════════════════════════════════════════
  // PROPIEDADES
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todas las propiedades disponibles.
  Future<Result<List<Propiedad>, Failure>> getPropiedades();

  /// Obtiene las propiedades configuradas para una piscina específica.
  Future<Result<List<PropiedadPiscina>, Failure>> getPropiedadesByPiscina(
    String piscinaId,
  );

  // ══════════════════════════════════════════════════════════════════════════
  // TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todas las tareas disponibles.
  Future<Result<List<Tarea>, Failure>> getTareas();

  /// Obtiene las tareas configuradas para una piscina específica.
  /// Incluye campos de scheduling (frecuencia, última ejecución, etc).
  Future<Result<List<TareaPiscina>, Failure>> getTareasByPiscina(
    String piscinaId,
  );

  // ══════════════════════════════════════════════════════════════════════════
  // MEDICIONES (sistema configurable de mediciones)
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todos los tipos de medición disponibles.
  Future<Result<List<MedicionTipo>, Failure>> getMedicionTipos();

  /// Obtiene un tipo de medición por ID.
  Future<Result<MedicionTipo, Failure>> getMedicionTipoById(int id);

  /// Obtiene los tipos de medición habilitados para una piscina.
  /// 
  /// Considera las propiedades asignadas a la piscina y las mediciones
  /// que cada propiedad habilita.
  Future<Result<List<MedicionTipo>, Failure>> getMedicionesByPiscina(
    String piscinaId,
  );

  /// Obtiene las relaciones propiedad-medición.
  Future<Result<List<PropiedadMedicion>, Failure>> getPropiedadMediciones();

  // ══════════════════════════════════════════════════════════════════════════
  // STOCK (productos que puede usar el piletero)
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene las marcas activas.
  Future<Result<List<Marca>, Failure>> getMarcas();

  /// Obtiene los items (productos) activos.
  Future<Result<List<Item>, Failure>> getItems();

  /// Obtiene las unidades de medida activas.
  Future<Result<List<UnidadMedida>, Failure>> getUnidades();

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  /// Sincroniza todos los catálogos con el servidor.
  ///
  /// Lee los cambios desde el cursor que guardó el servidor. Una lectura que
  /// falla **no avanza** el cursor (se reintenta desde el mismo punto), los
  /// borrados se aplican y, si el servidor dice «bajá todo», descarga todo y
  /// reemplaza recién al final. Si lo guardado es de otro usuario, lo descarta
  /// antes.
  Future<Result<void, Failure>> syncAll();

  /// «Forzar resincronización»: baja todos los catálogos y reemplaza los
  /// locales **al final**. Sin red, o si algo falla a mitad de camino, lo que
  /// hay en el teléfono queda como estaba.
  Future<Result<void, Failure>> forceResync();

  /// Vuelve a bajar un catálogo específico, con la misma garantía que
  /// [forceResync]: reemplaza al final y no toca el cursor.
  Future<Result<void, Failure>> syncCatalog(String catalogName);

  /// Obtiene la fecha de última sincronización de un catálogo.
  Future<DateTime?> getLastSyncDate(String catalogName);

  /// Borra el caché de un catálogo y deja la próxima bajada como completa.
  ///
  /// Borra **antes** de bajar: para «forzar» sin riesgo de quedarse sin datos
  /// usar [forceResync].
  Future<void> invalidateCatalog(String catalogName);

  /// Indica si el caché local contiene el mínimo necesario para Home
  /// (cuentas y piscinas no vacías). Usado para habilitar offline-first.
  /// Descarta antes lo guardado si es de otro usuario.
  Future<bool> hasMinimalLocalData();
}
