// lib/infra/sync/queue/models/visita_queue_item.dart
//
// Modelo Hive para items de cola de visitas.

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../queue_status.dart';

part 'visita_queue_item.g.dart';

/// Item de cola para visitas de pileteros.
///
/// Representa una entrada o salida pendiente de sincronizar.
@HiveType(typeId: 60)
class VisitaQueueItem extends HiveObject {
  VisitaQueueItem({
    required this.clientLocalId,
    required this.visitaId,
    required this.pileteroId,
    required this.cuentaId,
    required this.tipo,
    required this.timestamp,
    this.observacion,
    this.latitud,
    this.longitud,
    this.precisionMetros,
    this.status = QueueStatus.pending,
    this.attemptCount = 0,
    this.nextRetryAt,
    this.lastError,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Factory para crear una nueva entrada.
  factory VisitaQueueItem.entrada({
    required String pileteroId,
    required String cuentaId,
    String? observacion,
    double? latitud,
    double? longitud,
    int? precisionMetros,
  }) {
    final visitaId = const Uuid().v4();
    return VisitaQueueItem(
      clientLocalId: const Uuid().v4(),
      visitaId: visitaId,
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      tipo: 'entrada',
      timestamp: DateTime.now(),
      observacion: observacion,
      latitud: latitud,
      longitud: longitud,
      precisionMetros: precisionMetros,
    );
  }

  /// Factory para crear una nueva salida vinculada a una entrada.
  factory VisitaQueueItem.salida({
    required String visitaId, // El mismo que la entrada
    required String pileteroId,
    required String cuentaId,
    String? observacion,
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
      timestamp: DateTime.now(),
      observacion: observacion,
      latitud: latitud,
      longitud: longitud,
      precisionMetros: precisionMetros,
    );
  }

  /// ID único del item en la cola.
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

  /// Observaciones opcionales.
  @HiveField(6)
  final String? observacion;

  /// Latitud GPS (opcional, para futuro).
  @HiveField(7)
  final double? latitud;

  /// Longitud GPS (opcional, para futuro).
  @HiveField(8)
  final double? longitud;

  /// Precisión GPS en metros (opcional, para futuro).
  @HiveField(9)
  final int? precisionMetros;

  /// Estado de sincronización.
  @HiveField(10)
  QueueStatus status;

  /// Número de intentos de sincronización.
  @HiveField(11)
  int attemptCount;

  /// Cuándo reintentar.
  @HiveField(12)
  DateTime? nextRetryAt;

  /// Último error.
  @HiveField(13)
  String? lastError;

  /// Fecha de creación en la cola.
  @HiveField(14)
  final DateTime createdAt;

  /// Crea una copia con campos actualizados.
  VisitaQueueItem copyWith({
    QueueStatus? status,
    int? attemptCount,
    DateTime? nextRetryAt,
    String? lastError,
  }) {
    return VisitaQueueItem(
      clientLocalId: clientLocalId,
      visitaId: visitaId,
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      tipo: tipo,
      timestamp: timestamp,
      observacion: observacion,
      latitud: latitud,
      longitud: longitud,
      precisionMetros: precisionMetros,
      status: status ?? this.status,
      attemptCount: attemptCount ?? this.attemptCount,
      nextRetryAt: nextRetryAt ?? this.nextRetryAt,
      lastError: lastError ?? this.lastError,
      createdAt: createdAt,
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
        'observacion': observacion,
        'latitud': latitud,
        'longitud': longitud,
        'precision_metros': precisionMetros,
        'client_local_id': clientLocalId,
      };

  @override
  String toString() =>
      'VisitaQueueItem(tipo: $tipo, visitaId: $visitaId, status: $status)';
}
