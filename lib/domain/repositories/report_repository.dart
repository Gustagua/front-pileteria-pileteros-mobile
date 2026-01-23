import 'package:gustagua_core/gustagua_core.dart';

import '../core/result.dart';

/// Interfaz para gestión de reportes de piletería.
///
/// Los reportes se crean localmente, se encolan para upload y se
/// envían al servidor cuando hay conexión.
abstract interface class ReportRepository {
  // ══════════════════════════════════════════════════════════════════════════
  // LECTURA
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene reportes con filtros avanzados y paginación.
  ///
  /// [params] contiene todos los filtros ya resueltos (piscina_ids, no hotel_ids).
  /// Los filtros se aplican en el servidor para soportar paginación correctamente.
  Future<Result<List<Reporte>, Failure>> getReportesFiltered(
    ReporteQueryParams params,
  );

  /// Obtiene reportes del piletero actual desde el servidor (legacy).
  @Deprecated('Usar getReportesFiltered para filtros avanzados')
  Future<Result<List<Reporte>, Failure>> getReportes({
    DateTime? desde,
    DateTime? hasta,
    EstadoReporte? estado,
    int offset = 0,
    int limit = 20,
    String orderBy = 'fecha_creado',
    bool ascending = false,
  });

  /// Obtiene un reporte por ID (local o remoto).
  Future<Result<Reporte, Failure>> getReporteById(String id);

  /// Obtiene reportes de una piscina específica.
  Future<Result<List<Reporte>, Failure>> getReportesByPiscina(String piscinaId);

  /// Obtiene un borrador existente para una piscina (si existe).
  ///
  /// Útil para continuar un borrador en progreso al abrir el formulario.
  Future<Result<Reporte?, Failure>> getDraftByPiscina(String piscinaId);

  // ══════════════════════════════════════════════════════════════════════════
  // ESCRITURA
  // ══════════════════════════════════════════════════════════════════════════

  /// Crea un nuevo reporte (localmente).
  ///
  /// Retorna el reporte con su ID local generado.
  Future<Result<Reporte, Failure>> createReporte(ReporteCreate data);

  /// Actualiza un reporte existente (solo si es borrador).
  Future<Result<Reporte, Failure>> updateReporte(ReporteUpdate data);

  /// Elimina un reporte (solo si es borrador y no está en cola).
  Future<Result<void, Failure>> deleteReporte(String id);

  // ══════════════════════════════════════════════════════════════════════════
  // ITEMS Y TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene las tareas de un reporte/draft.
  Future<Result<List<ReporteTarea>, Failure>> getReporteTareas(String reporteId);

  /// Agrega o actualiza un item (medición) en el reporte.
  Future<Result<ReporteItem, Failure>> saveReporteItem(
    String reporteId,
    ReporteItemData data,
  );

  /// Elimina un item del reporte.
  Future<Result<void, Failure>> deleteReporteItem(
    String reporteId,
    String itemId,
  );

  /// Agrega o actualiza una tarea realizada en el reporte.
  Future<Result<ReporteTarea, Failure>> saveReporteTarea(
    String reporteId,
    ReporteTareaData data,
  );

  /// Elimina una tarea del reporte.
  Future<Result<void, Failure>> deleteReporteTarea(
    String reporteId,
    String tareaId,
  );

  // ══════════════════════════════════════════════════════════════════════════
  // IMÁGENES
  // ══════════════════════════════════════════════════════════════════════════

  /// Agrega una imagen al reporte.
  ///
  /// [imagePath] es la ruta local de la imagen a agregar.
  Future<Result<ReporteImagen, Failure>> addImage(
    String reporteId,
    String imagePath,
  );

  /// Elimina una imagen del reporte.
  Future<Result<void, Failure>> deleteImage(
    String reporteId,
    String imageId,
  );

  // ══════════════════════════════════════════════════════════════════════════
  // SUBMIT
  // ══════════════════════════════════════════════════════════════════════════

  /// Marca el reporte como enviado y lo encola para upload.
  ///
  /// Cambia estado a 'enviado' y agrega a la cola de upload.
  Future<Result<void, Failure>> submitReporte(String id);

  /// Verifica si el reporte puede ser enviado (validaciones).
  Future<Result<bool, Failure>> canSubmit(String id);
}

// ════════════════════════════════════════════════════════════════════════════
// DTOs para creación y actualización
// ════════════════════════════════════════════════════════════════════════════

/// Datos para crear un nuevo reporte.
class ReporteCreate {
  const ReporteCreate({
    required this.piscinaId,
    this.notas,
  });

  final String piscinaId;
  final String? notas;
}

/// Datos para actualizar un reporte existente.
class ReporteUpdate {
  const ReporteUpdate({
    required this.id,
    this.notas,
  });

  final String id;
  final String? notas;
}

/// Datos para agregar/actualizar un item de reporte.
class ReporteItemData {
  const ReporteItemData({
    this.id,
    required this.propiedadId,
    required this.valor,
  });

  final String? id;
  final String propiedadId;
  final double valor;
}

/// Datos para agregar/actualizar una tarea de reporte.
class ReporteTareaData {
  const ReporteTareaData({
    this.id,
    required this.tareaId,
    required this.completada,
    this.notas,
  });

  final String? id;
  final String tareaId;
  final bool completada;
  final String? notas;
}
