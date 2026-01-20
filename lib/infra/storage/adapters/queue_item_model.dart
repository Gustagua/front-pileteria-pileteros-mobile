import 'package:hive/hive.dart';

import 'hive_model_contract.dart';

part 'queue_item_model.g.dart';

/// Estado de un item en la cola de envío.
@HiveType(typeId: 18)
enum QueueItemStatus {
  @HiveField(0)
  pending,

  @HiveField(1)
  uploading,

  @HiveField(2)
  retrying,

  @HiveField(3)
  failed,

  @HiveField(4)
  completed,
}

/// Tipo de item en la cola.
@HiveType(typeId: 17)
enum QueueItemType {
  @HiveField(0)
  report,

  @HiveField(1)
  photo,
}

/// Modelo Hive para items en la cola de envío.
/// Almacenados encriptados en queue_box.
@HiveType(typeId: 15)
class QueueItemModel extends HiveObject with LocalOnlyModel, SyncableModel {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final QueueItemType type;

  @HiveField(2)
  final String localId;

  @HiveField(3)
  final String payload;

  @HiveField(4)
  final QueueItemStatus status;

  @HiveField(5)
  final int retryCount;

  @HiveField(6)
  final int maxRetries;

  @HiveField(7)
  final DateTime? lastAttemptAt;

  @HiveField(8)
  final DateTime? nextRetryAt;

  @HiveField(9)
  final String? errorMessage;

  @HiveField(10)
  final String? remoteId;

  @HiveField(11)
  final DateTime createdAt;

  @HiveField(12)
  @override
  final DateTime updatedAt;

  @HiveField(13)
  final int priority;

  @HiveField(14)
  final Map<String, dynamic>? metadata;

  @HiveField(15)
  @override
  final int schemaVersion;

  QueueItemModel({
    required this.id,
    required this.type,
    required this.localId,
    required this.payload,
    this.status = QueueItemStatus.pending,
    this.retryCount = 0,
    this.maxRetries = 5,
    this.lastAttemptAt,
    this.nextRetryAt,
    this.errorMessage,
    this.remoteId,
    required this.createdAt,
    required this.updatedAt,
    this.priority = 0,
    this.metadata,
    this.schemaVersion = 1,
  });

  /// Crea una copia con campos actualizados.
  QueueItemModel copyWith({
    String? id,
    QueueItemType? type,
    String? localId,
    String? payload,
    QueueItemStatus? status,
    int? retryCount,
    int? maxRetries,
    DateTime? lastAttemptAt,
    DateTime? nextRetryAt,
    String? errorMessage,
    String? remoteId,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? priority,
    Map<String, dynamic>? metadata,
    int? schemaVersion,
  }) {
    return QueueItemModel(
      id: id ?? this.id,
      type: type ?? this.type,
      localId: localId ?? this.localId,
      payload: payload ?? this.payload,
      status: status ?? this.status,
      retryCount: retryCount ?? this.retryCount,
      maxRetries: maxRetries ?? this.maxRetries,
      lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
      nextRetryAt: nextRetryAt ?? this.nextRetryAt,
      errorMessage: errorMessage ?? this.errorMessage,
      remoteId: remoteId ?? this.remoteId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
      priority: priority ?? this.priority,
      metadata: metadata ?? this.metadata,
      schemaVersion: schemaVersion ?? this.schemaVersion,
    );
  }

  /// Calcula el próximo tiempo de reintento con backoff exponencial.
  DateTime calculateNextRetry() {
    // Backoff exponencial: 30s, 1m, 2m, 4m, 8m...
    final baseSeconds = 30;
    final multiplier = 1 << retryCount; // 2^retryCount
    final delaySeconds = baseSeconds * multiplier;
    return DateTime.now().add(Duration(seconds: delaySeconds));
  }

  /// Verifica si el item puede ser reintentado.
  bool get canRetry => retryCount < maxRetries;

  /// Verifica si el item está en un estado terminal.
  bool get isTerminal =>
      status == QueueItemStatus.completed || status == QueueItemStatus.failed;

  /// Verifica si el item está listo para procesamiento.
  bool get isReady {
    if (status != QueueItemStatus.pending && status != QueueItemStatus.retrying) {
      return false;
    }
    if (nextRetryAt != null && DateTime.now().isBefore(nextRetryAt!)) {
      return false;
    }
    return true;
  }
}
