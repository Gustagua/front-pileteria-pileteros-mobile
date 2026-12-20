// lib/infra/sync/queue/models/report_queue_item.dart
//
// Modelo Hive para cola de upload de reportes (sistema modular).

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../base_queue_processor.dart';
import '../queue_status.dart';

part 'report_queue_item.g.dart';

/// Item de cola para upload de reportes de piletería.
///
/// Reemplaza al legacy `QueueItemModel` (typeId 15) con el sistema
/// modular basado en `BaseQueueProcessor`.
@HiveType(typeId: 70)
class ReportQueueItem extends HiveObject with QueueItemMixin {
  ReportQueueItem({
    required this.clientLocalId,
    required this.reporteLocalId,
    required this.piscinaId,
    required this.cuentaId,
    required this.fechaVisita,
    required this.payload,
    required this.imagePaths,
    this.imageUrls = const [],
    this.remoteId,
    this.status = QueueStatus.pending,
    this.attemptCount = 0,
    this.maxAttempts = 10,
    this.nextRetryAt,
    this.lastError,
    DateTime? createdAt,
    this.missingPhotoPaths = const [],
    this.processingStartedAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Factory para crear un item desde un draft serializado.
  factory ReportQueueItem.fromDraft({
    required String reporteLocalId,
    required String piscinaId,
    required String cuentaId,
    required DateTime fechaVisita,
    required String payload,
    required List<String> imagePaths,
  }) {
    return ReportQueueItem(
      clientLocalId: const Uuid().v4(),
      reporteLocalId: reporteLocalId,
      piscinaId: piscinaId,
      cuentaId: cuentaId,
      fechaVisita: fechaVisita,
      payload: payload,
      imagePaths: imagePaths,
    );
  }

  /// ID único del item en la cola (UUID, para idempotencia).
  @override
  @HiveField(0)
  final String clientLocalId;

  /// ID local del reporte (draft localId).
  @HiveField(1)
  final String reporteLocalId;

  /// ID de la piscina.
  @HiveField(2)
  final String piscinaId;

  /// ID de la cuenta.
  @HiveField(3)
  final String cuentaId;

  /// Fecha de la visita.
  @HiveField(4)
  final DateTime fechaVisita;

  /// Payload JSON serializado (ReportUploadPayload).
  @HiveField(5)
  final String payload;

  /// Paths locales de imágenes por subir.
  @HiveField(6)
  final List<String> imagePaths;

  /// URLs de imágenes ya subidas (se va rellenando).
  @HiveField(7)
  List<String> imageUrls;

  /// ID remoto del reporte (asignado post-upload).
  @HiveField(8)
  String? remoteId;

  /// Estado de sincronización.
  @override
  @HiveField(9)
  QueueStatus status;

  /// Número de intentos.
  @override
  @HiveField(10)
  int attemptCount;

  /// Máximo de intentos antes de marcar como fallido.
  @HiveField(11)
  final int maxAttempts;

  /// Cuándo reintentar.
  @override
  @HiveField(12)
  DateTime? nextRetryAt;

  /// Último error.
  @override
  @HiveField(13)
  String? lastError;

  /// Fecha de creación en la cola.
  @override
  @HiveField(14)
  final DateTime createdAt;

  /// Paths de fotos cuyo archivo ya no existe (o está vacío): no hay nada que
  /// esperar, el reporte se envía sin ellas, pero queda registrado cuáles
  /// faltaron.
  @HiveField(15)
  List<String> missingPhotoPaths;

  /// Cuándo pasó a `processing` (para rescatar los trabajos trabados).
  @override
  @HiveField(16)
  DateTime? processingStartedAt;

  /// Crea una copia con campos actualizados.
  ///
  /// Un argumento nulo conserva el valor actual. Para **borrar** el último
  /// error, la espera de reintento o la marca de «en proceso» (por ejemplo al
  /// pulsar «Reintentar») se usan [clearLastError], [clearNextRetryAt] y
  /// [clearProcessingStartedAt]: pasar `null` no alcanza (D-14).
  ReportQueueItem copyWith({
    QueueStatus? status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
    List<String>? imageUrls,
    String? remoteId,
    List<String>? missingPhotoPaths,
    DateTime? processingStartedAt,
    bool clearLastError = false,
    bool clearNextRetryAt = false,
    bool clearProcessingStartedAt = false,
  }) {
    return ReportQueueItem(
      clientLocalId: clientLocalId,
      reporteLocalId: reporteLocalId,
      piscinaId: piscinaId,
      cuentaId: cuentaId,
      fechaVisita: fechaVisita,
      payload: payload,
      imagePaths: imagePaths,
      imageUrls: imageUrls ?? this.imageUrls,
      remoteId: remoteId ?? this.remoteId,
      status: status ?? this.status,
      attemptCount: attemptCount ?? this.attemptCount,
      maxAttempts: maxAttempts,
      nextRetryAt: clearNextRetryAt ? null : (nextRetryAt ?? this.nextRetryAt),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      createdAt: createdAt,
      missingPhotoPaths: missingPhotoPaths ?? this.missingPhotoPaths,
      processingStartedAt: clearProcessingStartedAt
          ? null
          : (processingStartedAt ?? this.processingStartedAt),
    );
  }

  /// Copia lista para «Reintentar»: vuelve a `pending` con intentos en cero y
  /// **sin** el error anterior, la espera del reintento previo ni la marca de
  /// «en proceso» (D-14, T-14).
  ReportQueueItem resetForRetry() {
    return copyWith(
      status: QueueStatus.pending,
      attemptCount: 0,
      clearLastError: true,
      clearNextRetryAt: true,
      clearProcessingStartedAt: true,
    );
  }

  @override
  QueueItemMixin copyWithStatus({
    required QueueStatus status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
  }) {
    return copyWith(
      status: status,
      attemptCount: attemptCount,
      nextRetryAt: nextRetryAt,
      lastError: lastError,
    );
  }

  @override
  String toString() {
    return 'ReportQueueItem(clientLocalId: $clientLocalId, '
        'reporteLocalId: $reporteLocalId, piscinaId: $piscinaId, '
        'status: $status, attemptCount: $attemptCount)';
  }
}
