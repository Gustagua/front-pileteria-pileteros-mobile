import 'package:gustagua_core/gustagua_core.dart';

import '../core/result.dart';
import '../entities/medicion.dart';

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
  Future<Result<List<TareaPiscina>, Failure>> getTareasByPiscina(
    String piscinaId,
  );

  // ══════════════════════════════════════════════════════════════════════════
  // CONFIGURACIÓN DE TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene la configuración de tareas para una piscina.
  Future<Result<List<TaskConfig>, Failure>> getTaskConfigs(String piscinaId);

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
  /// que cada propiedad habilita. La propiedad "pileta" (base) siempre
  /// incluye mediciones obligatorias como pH y cloro.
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

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  /// Sincroniza todos los catálogos con el servidor (delta sync).
  ///
  /// Solo descarga los cambios desde la última sincronización.
  Future<Result<void, Failure>> syncAll();

  /// Sincroniza un catálogo específico.
  Future<Result<void, Failure>> syncCatalog(String catalogName);

  /// Obtiene la fecha de última sincronización de un catálogo.
  Future<DateTime?> getLastSyncDate(String catalogName);

  /// Invalida el caché de un catálogo (fuerza re-sync).
  Future<void> invalidateCatalog(String catalogName);
}
