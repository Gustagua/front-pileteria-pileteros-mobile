// lib/infra/sync/queue/models/stock_usage_queue_item.dart
//
// Modelo Hive para items de cola de uso de stock (productos usados).

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../queue_status.dart';

part 'stock_usage_queue_item.g.dart';

/// Item de cola para uso de productos de stock.
///
/// Representa el registro de productos usados en un reporte o visita.
@HiveType(typeId: 61)
class StockUsageQueueItem extends HiveObject {
  StockUsageQueueItem({
    required this.clientLocalId,
    required this.pileteroId,
    required this.cuentaId,
    required this.itemId,
    required this.cantidad,
    required this.timestamp,
    this.reporteLocalId,
    this.visitaId,
    this.observacion,
    this.status = QueueStatus.pending,
    this.attemptCount = 0,
    this.nextRetryAt,
    this.lastError,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Factory para crear un uso de stock asociado a reporte.
  factory StockUsageQueueItem.fromReport({
    required String pileteroId,
    required String cuentaId,
    required String itemId,
    required int cantidad,
    required String reporteLocalId,
    String? observacion,
  }) {
    return StockUsageQueueItem(
      clientLocalId: const Uuid().v4(),
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      itemId: itemId,
      cantidad: cantidad,
      timestamp: DateTime.now(),
      reporteLocalId: reporteLocalId,
      observacion: observacion,
    );
  }

  /// Factory para crear un uso de stock asociado a visita.
  factory StockUsageQueueItem.fromVisita({
    required String pileteroId,
    required String cuentaId,
    required String itemId,
    required int cantidad,
    required String visitaId,
    String? observacion,
  }) {
    return StockUsageQueueItem(
      clientLocalId: const Uuid().v4(),
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      itemId: itemId,
      cantidad: cantidad,
      timestamp: DateTime.now(),
      visitaId: visitaId,
      observacion: observacion,
    );
  }

  /// ID único del item en la cola.
  @HiveField(0)
  final String clientLocalId;

  /// ID del piletero que registró el uso.
  @HiveField(1)
  final String pileteroId;

  /// ID de la cuenta donde se usó.
  @HiveField(2)
  final String cuentaId;

  /// ID del producto de stock usado.
  @HiveField(3)
  final String itemId;

  /// Cantidad usada.
  @HiveField(4)
  final int cantidad;

  /// Timestamp del uso.
  @HiveField(5)
  final DateTime timestamp;

  /// ID local del reporte asociado (si aplica).
  @HiveField(6)
  final String? reporteLocalId;

  /// ID de la visita asociada (si aplica).
  @HiveField(7)
  final String? visitaId;

  /// Observaciones opcionales.
  @HiveField(8)
  final String? observacion;

  /// Estado de sincronización.
  @HiveField(9)
  QueueStatus status;

  /// Número de intentos de sincronización.
  @HiveField(10)
  int attemptCount;

  /// Cuándo reintentar.
  @HiveField(11)
  DateTime? nextRetryAt;

  /// Último error.
  @HiveField(12)
  String? lastError;

  /// Fecha de creación en la cola.
  @HiveField(13)
  final DateTime createdAt;

  /// Crea una copia con campos actualizados.
  StockUsageQueueItem copyWith({
    QueueStatus? status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
  }) {
    return StockUsageQueueItem(
      clientLocalId: clientLocalId,
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      itemId: itemId,
      cantidad: cantidad,
      timestamp: timestamp,
      reporteLocalId: reporteLocalId,
      visitaId: visitaId,
      observacion: observacion,
      status: status ?? this.status,
      attemptCount: attemptCount ?? this.attemptCount,
      nextRetryAt: nextRetryAt ?? this.nextRetryAt,
      lastError: lastError ?? this.lastError,
      createdAt: createdAt,
    );
  }

  /// Convierte a Map para envío a Supabase.
  Map<String, dynamic> toSupabaseMap() => {
        'piletero_id': pileteroId,
        'cuenta_id': cuentaId,
        'item_id': itemId,
        'cantidad': cantidad,
        'timestamp': timestamp.toIso8601String(),
        'reporte_local_id': reporteLocalId,
        'visita_id': visitaId,
        'observacion': observacion,
        'client_local_id': clientLocalId,
      };

  @override
  String toString() =>
      'StockUsageQueueItem(itemId: $itemId, cantidad: $cantidad, status: $status)';
}
