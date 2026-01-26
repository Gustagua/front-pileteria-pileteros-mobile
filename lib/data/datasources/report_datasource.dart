import 'package:gustagua_core/gustagua_core.dart';

import '../../infra/storage/adapters/report_draft_model.dart';

/// DataSource remoto para reportes (Supabase).
abstract interface class ReportRemoteDataSource {
  /// Obtiene reportes con filtros y paginación.
  ///
  /// [params] contiene todos los filtros ya resueltos (piscina_ids, no hotel_ids).
  /// Los filtros se aplican en el servidor para soportar paginación.
  Future<List<Reporte>> fetchReportesFiltered(ReporteQueryParams params);

  /// Obtiene reportes del piletero desde el servidor (legacy, usar fetchReportesFiltered).
  @Deprecated('Usar fetchReportesFiltered para filtros avanzados')
  Future<List<Reporte>> fetchReportes({
    required String userId,
    DateTime? desde,
    DateTime? hasta,
    EstadoReporte? estado,
  });

  /// Obtiene un reporte por ID.
  Future<Reporte?> fetchReporteById(String id);

  /// Obtiene reportes de una piscina.
  Future<List<Reporte>> fetchReportesByPiscina(String piscinaId);

  /// Sube un reporte al servidor.
  ///
  /// [localId] es el ID local para idempotencia.
  /// Retorna el reporte con su ID del servidor.
  Future<Reporte> uploadReporte(Reporte reporte, String localId);

  /// Sube una imagen de reporte al storage.
  ///
  /// [localPath] es la ruta local de la imagen.
  /// Retorna la URL del storage.
  Future<String> uploadImage(String reporteId, String localPath);
}

/// DataSource local para reportes (Hive).
///
/// Maneja borradores y reportes pendientes de envío.
abstract interface class ReportLocalDataSource {
  // ══════════════════════════════════════════════════════════════════════════
  // REPORTES
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda un reporte localmente.
  ///
  /// [localId] es un ID String opcional para nuevos reportes locales.
  /// Si se omite, se usa el id del reporte como String.
  Future<void> saveReporte(Reporte reporte, [String? localId]);

  /// Actualiza solo el estado (DraftStatus) de un draft existente, preservando todos los datos.
  Future<void> updateDraftStatus(String id, DraftStatus status);

  /// Obtiene el DraftStatus de un draft por ID.
  /// Retorna null si no existe.
  Future<DraftStatus?> getDraftStatus(String id);

  /// Obtiene un reporte por ID local.
  Future<Reporte?> getReporteById(String id);

  /// Obtiene todos los reportes locales (borradores + pendientes).
  Future<List<Reporte>> getLocalReportes();

  /// Obtiene borradores.
  Future<List<Reporte>> getDrafts();

  /// Obtiene un borrador existente para una piscina (si existe).
  ///
  /// Útil para continuar un borrador en progreso al abrir el formulario.
  Future<Reporte?> getDraftByPiscina(String piscinaId);

  /// Elimina un reporte local.
  Future<void> deleteReporte(String id);

  // ══════════════════════════════════════════════════════════════════════════
  // ITEMS
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda un item de reporte.
  Future<void> saveReporteItem(String reporteId, ReporteItem item);

  /// Obtiene items de un reporte.
  Future<List<ReporteItem>> getReporteItems(String reporteId);

  /// Elimina un item de reporte.
  Future<void> deleteReporteItem(String reporteId, String itemId);

  // ══════════════════════════════════════════════════════════════════════════
  // TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda una tarea de reporte.
  Future<void> saveReporteTarea(String reporteId, ReporteTarea tarea);

  /// Obtiene tareas de un reporte.
  Future<List<ReporteTarea>> getReporteTareas(String reporteId);

  /// Elimina una tarea de reporte.
  Future<void> deleteReporteTarea(String reporteId, String tareaId);

  // ══════════════════════════════════════════════════════════════════════════
  // IMÁGENES
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda metadatos de imagen de reporte.
  Future<void> saveReporteImagen(String reporteId, ReporteImagen imagen);

  /// Obtiene imágenes de un reporte.
  Future<List<ReporteImagen>> getReporteImagenes(String reporteId);

  /// Elimina una imagen de reporte.
  Future<void> deleteReporteImagen(String reporteId, String imagenId);

  // ══════════════════════════════════════════════════════════════════════════
  // MAPPING LOCAL <-> SERVER
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda el mapeo de ID local a ID del servidor.
  Future<void> saveIdMapping(String localId, String serverId);

  /// Obtiene el ID del servidor para un ID local.
  Future<String?> getServerIdForLocal(String localId);

  /// Verifica si un ID es local.
  bool isLocalId(String id);

  // ══════════════════════════════════════════════════════════════════════════
  // LIMPIEZA
  // ══════════════════════════════════════════════════════════════════════════

  /// Limpia borradores viejos (> TTL días).
  Future<int> cleanOldDrafts(int ttlDays);

  /// Limpia todos los datos locales de reportes.
  Future<void> clearAll();
}
