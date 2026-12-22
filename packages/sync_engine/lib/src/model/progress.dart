import 'job.dart';

/// En qué anda la cola, para la pantalla y la notificación.
enum SyncPhase {
  /// Nada que hacer ahora (puede haber trabajos esperando su próxima hora).
  idle,

  /// Hay un ciclo en curso.
  syncing,

  /// Sin conexión: lo pendiente espera a que vuelva la red.
  offline,

  /// Hace falta iniciar sesión para terminar de enviar.
  needsSession,

  /// El servidor pidió esperar (429): toda la cola frena.
  waiting,
}

/// La transferencia que está corriendo ahora.
final class ActiveTransfer {
  const ActiveTransfer({
    required this.jobId,
    required this.type,
    this.group,
    this.sentBytes = 0,
    this.totalBytes = 0,
  });

  final String jobId;
  final JobType type;

  /// El grupo del trabajo (por ejemplo, el reporte al que pertenece la foto).
  final String? group;

  /// Bytes enviados. Con `totalBytes` en 0, no se conoce el total.
  final int sentBytes;
  final int totalBytes;

  @override
  bool operator ==(Object other) =>
      other is ActiveTransfer &&
      other.jobId == jobId &&
      other.type == type &&
      other.group == group &&
      other.sentBytes == sentBytes &&
      other.totalBytes == totalBytes;

  @override
  int get hashCode => Object.hash(jobId, type, group, sentBytes, totalBytes);
}

/// Aviso de avance: una foto instantánea de la cola. La pantalla y lo nativo
/// (la notificación) la leen por `SyncProgressPort`; no tienen otra fuente.
final class SyncProgress {
  const SyncProgress({
    this.phase = SyncPhase.idle,
    this.pendingJobs = 0,
    this.invalidJobs = 0,
    this.pendingBytes = 0,
    this.pendingPhotos = 0,
    this.active,
    this.lastFullSyncAt,
    this.waitingUntil,
    this.photosWaitForWifi = false,
  });

  final SyncPhase phase;

  /// Trabajos que faltan enviar (pendientes y en vuelo) del usuario actual.
  final int pendingJobs;

  /// Trabajos inválidos: lo que «necesita atención».
  final int invalidJobs;

  /// Bytes por subir de lo pendiente (las fotos).
  final int pendingBytes;

  /// Cuántas fotos faltan enviar (pendientes y en vuelo, la que está subiendo
  /// incluida) del usuario actual. Es una parte de [pendingJobs]: la notificación
  /// cuenta solo estas («Foto 2 de 3»), no los datos ni las visitas.
  final int pendingPhotos;

  /// La transferencia en curso, si hay una.
  final ActiveTransfer? active;

  /// Última vez que la cola quedó vacía de pendientes.
  final DateTime? lastFullSyncAt;

  /// Con la fase [SyncPhase.waiting], hasta cuándo el servidor pidió esperar
  /// (un 429): a esa hora el motor vuelve a probar solo. `null` en las demás
  /// fases.
  final DateTime? waitingUntil;

  /// Hay fotos pendientes y no salen porque el piletero eligió «Subir fotos
  /// solo con Wi-Fi» y la red de ahora no es Wi-Fi. Los datos del reporte y las
  /// visitas no esperan. [pendingBytes] dice cuántos MB de fotos quedan.
  final bool photosWaitForWifi;

  /// «Todo enviado»: nada pendiente ni inválido.
  bool get isAllSent => pendingJobs == 0 && invalidJobs == 0;

  @override
  bool operator ==(Object other) =>
      other is SyncProgress &&
      other.phase == phase &&
      other.pendingJobs == pendingJobs &&
      other.invalidJobs == invalidJobs &&
      other.pendingBytes == pendingBytes &&
      other.pendingPhotos == pendingPhotos &&
      other.active == active &&
      other.lastFullSyncAt == lastFullSyncAt &&
      other.waitingUntil == waitingUntil &&
      other.photosWaitForWifi == photosWaitForWifi;

  @override
  int get hashCode => Object.hash(
        phase,
        pendingJobs,
        invalidJobs,
        pendingBytes,
        pendingPhotos,
        active,
        lastFullSyncAt,
        waitingUntil,
        photosWaitForWifi,
      );

  @override
  String toString() => 'SyncProgress(${phase.name}, pendientes=$pendingJobs, '
      'inválidos=$invalidJobs)';
}
