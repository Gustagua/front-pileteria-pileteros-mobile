// lib/infra/sync/queue/models/visita_queue_item.dart
//
// Modelo Hive para items de cola de visitas.

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../base_queue_processor.dart';
import '../queue_status.dart';

part 'visita_queue_item.g.dart';

/// Item de cola para visitas de pileteros.
///
/// Representa una entrada o salida pendiente de sincronizar.
@HiveType(typeId: 60)
class VisitaQueueItem extends HiveObject implements QueueItemMixin {
  VisitaQueueItem({
    required this.clientLocalId,
    required this.visitaId,
    required this.pileteroId,
    required this.cuentaId,
    required this.tipo,
    required this.timestamp,
    this.latitud,
    this.longitud,
    this.precisionMetros,
    this.status = QueueStatus.pending,
    this.attemptCount = 0,
    this.nextRetryAt,
    this.lastError,
    this.processingStartedAt,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Factory para crear una nueva entrada.
  ///
  /// [visitaId] y [timestamp] son los que registró la pantalla (y que quedaron
  /// en el caché local): la salida los usará para emparejarse con esta entrada.
  factory VisitaQueueItem.entrada({
    required String visitaId,
    required String pileteroId,
    required String cuentaId,
    required DateTime timestamp,
    double? latitud,
    double? longitud,
    int? precisionMetros,
  }) {
    return VisitaQueueItem(
      clientLocalId: const Uuid().v4(),
      visitaId: visitaId,
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      tipo: 'entrada',
      timestamp: timestamp,
      latitud: latitud,
      longitud: longitud,
      precisionMetros: precisionMetros,
    );
  }

  /// Factory para crear una nueva salida vinculada a una entrada.
  ///
  /// [timestamp] es la hora que registró la pantalla al hacer la salida.
  factory VisitaQueueItem.salida({
    required String visitaId, // El mismo que la entrada
    required String pileteroId,
    required String cuentaId,
    required DateTime timestamp,
    double? latitud,
    double? longitud,
    int? precisionMetros,
  }) {
    return VisitaQueueItem(
      clientLocalId: const Uuid().v4(),
      visitaId: visitaId, // Reutiliza el visitaId de la entrada
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      tipo: 'salida',
      timestamp: timestamp,
      latitud: latitud,
      longitud: longitud,
      precisionMetros: precisionMetros,
    );
  }

  /// ID único del item en la cola.
  @override
  @HiveField(0)
  final String clientLocalId;

  /// ID de la visita (compartido entre entrada y salida).
  @HiveField(1)
  final String visitaId;

  /// ID del piletero.
  @HiveField(2)
  final String pileteroId;

  /// ID de la cuenta/hotel.
  @HiveField(3)
  final String cuentaId;

  /// Tipo: 'entrada' o 'salida'.
  @HiveField(4)
  final String tipo;

  /// Timestamp del evento.
  @HiveField(5)
  final DateTime timestamp;

  /// Latitud GPS (opcional, para futuro).
  @HiveField(6)
  final double? latitud;

  /// Longitud GPS (opcional, para futuro).
  @HiveField(7)
  final double? longitud;

  /// Precisión GPS en metros (opcional, para futuro).
  @HiveField(8)
  final int? precisionMetros;

  /// Estado de sincronización.
  @override
  @HiveField(9)
  QueueStatus status;

  /// Número de intentos de sincronización.
  @override
  @HiveField(10)
  int attemptCount;

  /// Cuándo reintentar.
  @override
  @HiveField(11)
  DateTime? nextRetryAt;

  /// Último error.
  @override
  @HiveField(12)
  String? lastError;

  /// Fecha de creación en la cola.
  @override
  @HiveField(13)
  final DateTime createdAt;

  /// Timestamp cuando el item entró a estado 'processing'.
  /// Usado para detectar items "stuck" (app crasheó durante procesamiento).
  @override
  @HiveField(14)
  final DateTime? processingStartedAt;

  /// Crea una copia con campos actualizados.
  VisitaQueueItem copyWith({
    QueueStatus? status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
    DateTime? processingStartedAt,
  }) {
    return VisitaQueueItem(
      clientLocalId: clientLocalId,
      visitaId: visitaId,
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      tipo: tipo,
      timestamp: timestamp,
      latitud: latitud,
      longitud: longitud,
      precisionMetros: precisionMetros,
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

  /// True si es una entrada.
  bool get isEntrada => tipo == 'entrada';

  /// True si es una salida.
  bool get isSalida => tipo == 'salida';

  /// Convierte a Map para envío a Supabase.
  Map<String, dynamic> toSupabaseMap() => {
        'visita_id': visitaId,
        'piletero_id': pileteroId,
        'cuenta_id': cuentaId,
        'tipo': tipo,
        'timestamp': timestamp.toIso8601String(),
        'latitud': latitud,
        'longitud': longitud,
      };

  @override
  String toString() =>
      'VisitaQueueItem(tipo: $tipo, visitaId: $visitaId, status: $status)';
}
