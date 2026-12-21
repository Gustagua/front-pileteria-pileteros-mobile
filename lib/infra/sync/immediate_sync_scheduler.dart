// lib/infra/sync/immediate_sync_scheduler.dart
//
// Puerto mínimo para pedir una subida inmediata de lo pendiente.
//
// Existe para que quien solo necesita «disparar una sincronización» (el
// repositorio de la cola, el caso de uso de sincronización completa) no
// arrastre `BackgroundSyncService`, que importa Workmanager y no compila en
// tests de Linux (el paquete `workmanager_apple` no encaja con su interfaz).

/// Pide que se procese pronto lo que haya en la cola.
abstract interface class ImmediateSyncScheduler {
  /// Programa una sincronización única inmediata.
  Future<void> scheduleImmediateSync();
}
