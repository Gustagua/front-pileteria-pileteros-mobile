import 'dart:convert';

import '../core/result.dart';

/// Estado de un item en la cola de upload.
enum QueueItemStatus {
  /// Pendiente de envío
  pending,

  /// Enviándose actualmente
  uploading,

  /// Falló el envío (reintentará)
  failed,

  /// Enviado exitosamente
  completed,
}

/// Representa un item en la cola de upload.
class QueueItem {
  const QueueItem({
    required this.id,
    required this.reporteId,
    required this.status,
    required this.createdAt,
    this.payload,
    this.lastAttemptAt,
    this.attemptCount = 0,
    this.errorMessage,
  });

  final String id;
  final String reporteId;
  /// JSON serializado con todos los datos del reporte.
  /// El Worker lee de aquí, NO del draftsBox.
  final String? payload;
  final QueueItemStatus status;
  final DateTime createdAt;
  final DateTime? lastAttemptAt;
  final int attemptCount;
  final String? errorMessage;
}

// ══════════════════════════════════════════════════════════════════════════════
// PAYLOAD SERIALIZADO
// ══════════════════════════════════════════════════════════════════════════════

/// Payload serializable para la cola de upload.
/// Contiene TODOS los datos necesarios para subir el reporte.
/// Se serializa a JSON al encolar y se deserializa en el Worker.
class ReportUploadPayload {
  const ReportUploadPayload({
    required this.localId,
    required this.piscinaId,
    required this.cuentaId,
    required this.fechaVisita,
    required this.mediciones,
    required this.tareas,
    required this.productos,
    required this.fotosPaths,
    this.observacionGeneral,
    this.estadoPiscina,
  });

  final String localId;
  final String piscinaId;
  final String cuentaId;
  final DateTime fechaVisita;
  final List<PayloadMedicion> mediciones;
  final List<PayloadTarea> tareas;
  final List<PayloadProducto> productos;
  final List<String> fotosPaths;
  final String? observacionGeneral;
  final int? estadoPiscina;

  Map<String, dynamic> toJson() => {
    'localId': localId,
    'piscinaId': piscinaId,
    'cuentaId': cuentaId,
    'fechaVisita': fechaVisita.toIso8601String(),
    'mediciones': mediciones.map((m) => m.toJson()).toList(),
    'tareas': tareas.map((t) => t.toJson()).toList(),
    'productos': productos.map((p) => p.toJson()).toList(),
    'fotosPaths': fotosPaths,
    'observacionGeneral': observacionGeneral,
    'estadoPiscina': estadoPiscina,
  };

  factory ReportUploadPayload.fromJson(Map<String, dynamic> json) {
    return ReportUploadPayload(
      localId: json['localId'] as String,
      piscinaId: json['piscinaId'] as String,
      cuentaId: json['cuentaId'] as String,
      fechaVisita: DateTime.parse(json['fechaVisita'] as String),
      mediciones: (json['mediciones'] as List)
          .map((m) => PayloadMedicion.fromJson(m as Map<String, dynamic>))
          .toList(),
      tareas: (json['tareas'] as List)
          .map((t) => PayloadTarea.fromJson(t as Map<String, dynamic>))
          .toList(),
      productos: (json['productos'] as List)
          .map((p) => PayloadProducto.fromJson(p as Map<String, dynamic>))
          .toList(),
      fotosPaths: (json['fotosPaths'] as List).cast<String>(),
      observacionGeneral: json['observacionGeneral'] as String?,
      estadoPiscina: json['estadoPiscina'] as int?,
    );
  }

  String serialize() => jsonEncode(toJson());

  static ReportUploadPayload deserialize(String json) {
    return ReportUploadPayload.fromJson(jsonDecode(json) as Map<String, dynamic>);
  }
}

class PayloadMedicion {
  const PayloadMedicion({
    required this.medicionTipoId,
    this.valorNumerico,
    this.valorEnum,
    this.observacion,
  });

  final int medicionTipoId;
  final double? valorNumerico;
  final String? valorEnum;
  final String? observacion;

  Map<String, dynamic> toJson() => {
    'medicionTipoId': medicionTipoId,
    'valorNumerico': valorNumerico,
    'valorEnum': valorEnum,
    'observacion': observacion,
  };

  factory PayloadMedicion.fromJson(Map<String, dynamic> json) {
    return PayloadMedicion(
      medicionTipoId: json['medicionTipoId'] as int,
      valorNumerico: (json['valorNumerico'] as num?)?.toDouble(),
      valorEnum: json['valorEnum'] as String?,
      observacion: json['observacion'] as String?,
    );
  }
}

class PayloadTarea {
  const PayloadTarea({
    required this.tareaId,
    required this.completada,
    this.observacion,
  });

  final String tareaId;
  final bool completada;
  final String? observacion;

  Map<String, dynamic> toJson() => {
    'tareaId': tareaId,
    'completada': completada,
    'observacion': observacion,
  };

  factory PayloadTarea.fromJson(Map<String, dynamic> json) {
    return PayloadTarea(
      tareaId: json['tareaId'] as String,
      completada: json['completada'] as bool,
      observacion: json['observacion'] as String?,
    );
  }
}

class PayloadProducto {
  const PayloadProducto({
    required this.productoId,
    required this.cantidad,
    this.unidadMedidaId,
    this.observacion,
  });

  final String productoId;
  final double cantidad;
  final String? unidadMedidaId;
  final String? observacion;

  Map<String, dynamic> toJson() => {
    'productoId': productoId,
    'cantidad': cantidad,
    'unidadMedidaId': unidadMedidaId,
    'observacion': observacion,
  };

  factory PayloadProducto.fromJson(Map<String, dynamic> json) {
    return PayloadProducto(
      productoId: json['productoId'] as String,
      cantidad: (json['cantidad'] as num).toDouble(),
      unidadMedidaId: json['unidadMedidaId'] as String?,
      observacion: json['observacion'] as String?,
    );
  }
}

/// Interfaz para gestión de la cola de upload.
///
/// Los reportes (con sus fotos) se encolan en el motor de sincronización, que
/// los envía con la app abierta (SYNC-26, mobile#42). Ya no hay tarea de fondo.
///
/// Esta interfaz solo maneja: encolar, consultar, gestionar (retry/cancel).
/// El procesamiento real lo hace el motor (`lib/infra/sync/runtime/`).
abstract interface class QueueRepository {
  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todos los items en cola.
  Future<Result<List<QueueItem>, Failure>> getQueueItems();

  /// Obtiene items pendientes de envío.
  Future<Result<List<QueueItem>, Failure>> getPendingItems();

  /// Obtiene el item en cola para un reporte específico.
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(String reporteId);

  /// Cuenta de items en cola por estado.
  Future<Result<Map<QueueItemStatus, int>, Failure>> getQueueStats();

  // ══════════════════════════════════════════════════════════════════════════
  // OPERACIONES
  // ══════════════════════════════════════════════════════════════════════════

  /// Agrega un reporte (y sus fotos) a la cola de upload.
  ///
  /// El motor se despierta solo y lo envía.
  ///
  /// Si una foto del borrador ya no tiene su archivo, devuelve un
  /// `MissingPhotosFailure` con sus rutas. Con esas rutas en [withoutPhotos] el
  /// reporte se encola igual y esas fotos se descartan con constancia.
  Future<Result<QueueItem, Failure>> enqueue(
    String reporteId, {
    Set<String> withoutPhotos = const {},
  });

  /// Reintenta un item específico que falló.
  /// 
  /// Resetea el contador de reintentos y lo marca como pending.
  Future<Result<void, Failure>> retry(String queueItemId);

  /// Cancela un item en cola (lo elimina sin enviar).
  Future<Result<void, Failure>> cancel(String queueItemId);

  /// Limpia items completados de la cola.
  Future<Result<int, Failure>> clearCompleted();

  /// Recarga el estado de la cola desde disco.
  ///
  /// Con el motor nuevo no hay otro proceso que escriba la cola: no hace nada.
  /// Queda por la cola vieja, que sí se escribía desde un isolate de fondo.
  Future<Result<void, Failure>> refreshFromDisk();

  // ══════════════════════════════════════════════════════════════════════════
  // EVENTOS
  // ══════════════════════════════════════════════════════════════════════════

  /// Stream de cambios en la cola.
  Stream<List<QueueItem>> watchQueue();

  /// Stream de items completados (para notificaciones en UI).
  Stream<QueueItem> watchCompleted();
}
