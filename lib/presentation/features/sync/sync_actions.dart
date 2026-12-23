// lib/presentation/features/sync/sync_actions.dart
//
// Lo que la pantalla «Sincronización» le pide al motor (SYNC-32). Es un puerto
// de la pantalla: la pantalla se programa contra el contrato de avisos del
// paquete `sync_engine` (SyncProgressPort + JobStore) y contra este, sin
// conocer el motor real. M-39b lo conecta con el motor y el exportador.

/// Cómo terminó un «Descartar».
final class DiscardReport {
  const DiscardReport(this.removed, {this.originalStays = false});

  /// Los ids que salieron de la cola.
  final List<String> removed;

  /// Se descartó una foto sacada de nuevo, pero la original ya había llegado y
  /// sigue en el reporte.
  final bool originalStays;
}

/// Acciones del piletero sobre la cola. Todas pueden fallar: la pantalla
/// atrapa la excepción y muestra un aviso en lenguaje llano.
abstract interface class SyncActions {
  /// «Sincronizar ahora»: corre un ciclo y termina cuando ese ciclo terminó.
  Future<void> syncNow();

  /// «Reintentar» un trabajo inválido: lo devuelve a pendiente y despierta al
  /// motor.
  Future<void> retry(String jobId);

  /// «Descartar» un trabajo, con todo lo que depende de él. Una foto se
  /// descarta **con constancia**: el servidor se entera y el reporte muestra
  /// «1 foto no se pudo enviar» (P-10, contrato de sincronización §4). Una que
  /// el servidor ya había descartado solo sale de la cola.
  Future<DiscardReport> discard(String jobId);

  /// «Exportar» lo del trabajo (su reporte o su visita) para mandárselo a
  /// soporte.
  Future<void> export(String jobId);

  /// «Sacar de nuevo» una foto que no se puede subir. Devuelve `false` si el
  /// piletero cerró la cámara sin sacar nada.
  Future<bool> retakePhoto(String jobId);
}
