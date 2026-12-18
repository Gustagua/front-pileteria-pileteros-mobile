// lib/infra/sync/queue/models/add_product_queue_item.dart
//
// Modelo Hive para cola de añadir productos a reportes existentes.

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../base_queue_processor.dart';
import '../queue_status.dart';

part 'add_product_queue_item.g.dart';

/// Item de cola para añadir producto a un reporte existente.
///
/// Esta cola es separada de la cola de reportes para no interferir
/// con el flujo de creación de reportes.
///
/// Validaciones que hace el backend:
/// - Solo el piletero dueño puede agregar
/// - Máximo 24 horas desde creación del reporte
/// - Limpia la revisión si estaba revisado
@HiveType(typeId: 69)
class AddProductQueueItem extends HiveObject with QueueItemMixin {
  AddProductQueueItem({
    required this.clientLocalId,
    required this.reporteId,
    required this.itemId,
    required this.cantidadUsada,
    required this.nombreSnapshot,
    required this.marcaSnapshot,
    required this.addedAt,
    required this.pileteroId,
    this.status = QueueStatus.pending,
    this.attemptCount = 0,
    this.nextRetryAt,
    this.lastError,
    this.processingStartedAt,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Factory para crear un item de cola.
  factory AddProductQueueItem.create({
    required int reporteId,
    required int itemId,
    required double cantidadUsada,
    required String nombreSnapshot,
    required String marcaSnapshot,
    required String pileteroId,
  }) {
    return AddProductQueueItem(
      clientLocalId: const Uuid().v4(),
      reporteId: reporteId,
      itemId: itemId,
      cantidadUsada: cantidadUsada,
      nombreSnapshot: nombreSnapshot,
      marcaSnapshot: marcaSnapshot,
      addedAt: DateTime.now(),
      pileteroId: pileteroId,
    );
  }

  /// ID único del item en la cola (para idempotencia).
  @override
  @HiveField(0)
  final String clientLocalId;

  /// ID del reporte al que se añade el producto.
  @HiveField(1)
  final int reporteId;

  /// ID del producto de stock.
  @HiveField(2)
  final int itemId;

  /// Cantidad usada.
  @HiveField(3)
  final double cantidadUsada;

  /// Snapshot del nombre del producto.
  @HiveField(4)
  final String nombreSnapshot;

  /// Snapshot de la marca.
  @HiveField(5)
  final String marcaSnapshot;

  /// Timestamp local de cuando se agregó.
  @HiveField(6)
  final DateTime addedAt;

  /// ID del piletero que agrega (para verificación).
  @HiveField(7)
  final String pileteroId;

  /// Estado de sincronización.
  @override
  @HiveField(8)
  QueueStatus status;

  /// Número de intentos.
  @override
  @HiveField(9)
  int attemptCount;

  /// Cuándo reintentar.
  @override
  @HiveField(10)
  DateTime? nextRetryAt;

  /// Último error.
  @override
  @HiveField(11)
  String? lastError;

  /// Fecha de creación en la cola.
  @override
  @HiveField(12)
  final DateTime createdAt;

  /// Cuándo pasó a `processing` (para rescatar los trabajos trabados).
  @override
  @HiveField(13)
  DateTime? processingStartedAt;

  /// Crea una copia con campos actualizados.
  AddProductQueueItem copyWith({
    QueueStatus? status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
    DateTime? processingStartedAt,
  }) {
    return AddProductQueueItem(
      clientLocalId: clientLocalId,
      reporteId: reporteId,
      itemId: itemId,
      cantidadUsada: cantidadUsada,
      nombreSnapshot: nombreSnapshot,
      marcaSnapshot: marcaSnapshot,
      addedAt: addedAt,
      pileteroId: pileteroId,
      status: status ?? this.status,
      attemptCount: attemptCount ?? this.attemptCount,
      nextRetryAt: nextRetryAt ?? this.nextRetryAt,
      lastError: lastError ?? this.lastError,
      processingStartedAt: processingStartedAt ?? this.processingStartedAt,
      createdAt: createdAt,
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
    return 'AddProductQueueItem(clientLocalId: $clientLocalId, '
        'reporteId: $reporteId, itemId: $itemId, '
        'cantidad: $cantidadUsada, status: $status)';
  }
}
