/// Eventos de sincronización para el bus de estado.
///
/// Estos eventos se emiten desde el worker/sync engine y son
/// consumidos por las vistas para actualizar la UI en tiempo real.
sealed class SyncEvent {
  const SyncEvent();
}

// ══════════════════════════════════════════════════════════════════════════
// EVENTOS DE CICLO DE SYNC
// ══════════════════════════════════════════════════════════════════════════

/// Ciclo de sincronización iniciado.
class SyncCycleStarted extends SyncEvent {
  const SyncCycleStarted(this.itemsAvailable);
  
  /// Cantidad de items disponibles para procesar.
  final int itemsAvailable;
}

/// Ciclo de sincronización completado.
class SyncCycleCompleted extends SyncEvent {
  const SyncCycleCompleted({
    required this.processed,
    required this.succeeded,
    required this.failed,
    required this.requeued,
  });
  
  final int processed;
  final int succeeded;
  final int failed;
  final int requeued;
}

// ══════════════════════════════════════════════════════════════════════════
// EVENTOS DE ITEMS INDIVIDUALES
// ══════════════════════════════════════════════════════════════════════════

/// Item comenzó a procesarse.
class ItemStarted extends SyncEvent {
  const ItemStarted(this.localId);
  final String localId;
}

/// Progreso de upload de un item (imágenes).
class ItemProgress extends SyncEvent {
  const ItemProgress(this.localId, this.uploaded, this.total);
  
  final String localId;
  final int uploaded;
  final int total;
  
  double get progress => total > 0 ? uploaded / total : 0;
}

/// Item procesado exitosamente.
class ItemSucceeded extends SyncEvent {
  const ItemSucceeded(this.localId, {this.remoteId});
  
  final String localId;
  final int? remoteId;
}

/// Item programado para reintento.
class ItemRetryScheduled extends SyncEvent {
  const ItemRetryScheduled(
    this.localId,
    this.nextAttemptAt, {
    this.isTransient = true,
  });
  
  final String localId;
  final DateTime nextAttemptAt;
  
  /// True si el error es transitorio (red, timeout).
  /// False si es permanente (datos inválidos).
  final bool isTransient;
}

/// Item falló definitivamente.
class ItemFailed extends SyncEvent {
  const ItemFailed(
    this.localId,
    this.error, {
    this.isDefinitive = false,
  });
  
  final String localId;
  final String error;
  
  /// True si el error es definitivo y no se reintentará.
  final bool isDefinitive;
}

// ══════════════════════════════════════════════════════════════════════════
// EVENTOS DE COLA
// ══════════════════════════════════════════════════════════════════════════

/// Item agregado a la cola.
class QueueItemAdded extends SyncEvent {
  const QueueItemAdded(this.localId);
  final String localId;
}

/// Item eliminado de la cola.
class QueueItemRemoved extends SyncEvent {
  const QueueItemRemoved(this.localId);
  final String localId;
}

/// Cola limpiada (items completados eliminados).
class QueueCleared extends SyncEvent {
  const QueueCleared(this.removedCount);
  final int removedCount;
}
