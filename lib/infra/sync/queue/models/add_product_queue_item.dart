// lib/infra/sync/queue/models/add_product_queue_item.dart
//
// Modelo Hive para cola de añadir productos a reportes existentes.

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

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
class AddProductQueueItem extends HiveObject {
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
  @HiveField(8)
  QueueStatus status;

  /// Número de intentos.
  @HiveField(9)
  int attemptCount;

  /// Cuándo reintentar.
  @HiveField(10)
  DateTime? nextRetryAt;

  /// Último error.
  @HiveField(11)
  String? lastError;

  /// Fecha de creación en la cola.
  @HiveField(12)
  final DateTime createdAt;

  /// Crea una copia con campos actualizados.
  AddProductQueueItem copyWith({
    QueueStatus? status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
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
      createdAt: createdAt,
    );
  }

  @override
  String toString() {
    return 'AddProductQueueItem(clientLocalId: $clientLocalId, '
        'reporteId: $reporteId, itemId: $itemId, '
        'cantidad: $cantidadUsada, status: $status)';
  }
}
