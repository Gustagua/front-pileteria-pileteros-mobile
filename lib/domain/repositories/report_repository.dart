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
  // AÑADIR PRODUCTOS A REPORTES EXISTENTES
  // ══════════════════════════════════════════════════════════════════════════

  /// Verifica si se puede agregar productos a un reporte existente.
  ///
  /// Retorna información sobre si se puede agregar y cuánto tiempo queda.
  /// Solo el piletero dueño puede agregar, y máximo 24h desde creación.
  Future<Result<AddProductPermission, Failure>> canAddProduct(int reporteId);

  /// Añade un producto a un reporte existente.
  ///
  /// El producto se encola para sincronización. El timestamp local se guarda
  /// en `added_at` y el reporte se marca como no revisado.
  Future<Result<void, Failure>> addProductToReport(AddProductData data);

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
  ///
  /// Si una foto ya no tiene su archivo devuelve un `MissingPhotosFailure`; con
  /// sus rutas en [withoutPhotos] el reporte se envía sin esas fotos y el
  /// servidor deja constancia («1 foto no se pudo enviar»).
  Future<Result<void, Failure>> submitReporte(
    String id, {
    Set<String> withoutPhotos = const {},
  });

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

/// Permiso para agregar productos a un reporte existente.
class AddProductPermission {
  const AddProductPermission({
    required this.canAdd,
    this.hoursRemaining,
    this.deadline,
    this.reason,
  });

  /// Si se puede agregar productos.
  final bool canAdd;

  /// Horas restantes hasta que expire (si canAdd es true).
  final double? hoursRemaining;

  /// Fecha límite para agregar productos.
  final DateTime? deadline;

  /// Razón por la que no se puede agregar (si canAdd es false).
  final String? reason;
}

/// Datos para agregar un producto a un reporte existente.
class AddProductData {
  const AddProductData({
    required this.reporteId,
    required this.itemId,
    required this.cantidadUsada,
    required this.nombreSnapshot,
    required this.marcaSnapshot,
  });

  /// ID del reporte al que se añade el producto.
  final int reporteId;

  /// ID del producto de stock.
  final int itemId;

  /// Cantidad usada.
  final double cantidadUsada;

  /// Nombre del producto (snapshot).
  final String nombreSnapshot;

  /// Marca del producto (snapshot).
  final String marcaSnapshot;
}
