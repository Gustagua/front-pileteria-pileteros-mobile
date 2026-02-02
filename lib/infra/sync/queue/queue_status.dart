// lib/infra/sync/queue/queue_status.dart
//
// Estados compartidos para items en cualquier cola.

import 'package:hive/hive.dart';

part 'queue_status.g.dart';

/// Estado de un item en cualquier cola.
@HiveType(typeId: 64)
enum QueueStatus {
  /// Pendiente de procesar.
  @HiveField(0)
  pending,

  /// Procesándose actualmente.
  @HiveField(1)
  processing,

  /// Esperando retry (con backoff).
  @HiveField(2)
  retrying,

  /// Procesado exitosamente.
  @HiveField(3)
  completed,

  /// Fallo permanente (no reintentar).
  @HiveField(4)
  failed,
}
