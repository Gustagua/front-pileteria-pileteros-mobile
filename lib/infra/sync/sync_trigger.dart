// lib/infra/sync/sync_trigger.dart
//
// Pide la subida de lo pendiente cuando la app se abre en frío o vuelve a
// primer plano (D-02). Antes, el registro de las tareas de fondo quedaba atado
// al login con contraseña: con la sesión viva, abrir la app no subía nada.
//
// No importa Workmanager: recibe por parámetro lo que necesita, así se prueba
// sin plataforma (el archivo de `BackgroundSyncService` no compila en tests).

import 'queue/base_queue_processor.dart' show QueueItemMixin;
import 'queue/queue_status.dart';
import '../logging/logger_port.dart';
import '../storage/worker_auth_storage.dart';

/// True si el ítem todavía no terminó: `pending`, `retrying` o `processing`.
///
/// `processing` cuenta a propósito: un ítem que quedó «en proceso» porque el
/// proceso murió lo rescata el procesador al iniciar la corrida (#20), pero
/// solo si hay una corrida.
bool isQueueItemOutstanding(QueueItemMixin item) {
  final status = item.status;
  return status == QueueStatus.pending ||
      status == QueueStatus.retrying ||
      status == QueueStatus.processing;
}

/// True si alguno de [items] no terminó.
bool anyQueueItemOutstanding(Iterable<QueueItemMixin> items) =>
    items.any(isQueueItemOutstanding);

/// Deja en [WorkerAuthStorage] el token de acceso vigente de la sesión de la
/// app, para que el worker lo use tal cual (nunca lo renueva).
///
/// Devuelve `true` si el worker va a encontrar un token válido: hay
/// credenciales guardadas y el token no venció. Si el token venció o no hay
/// sesión, devuelve `false` y no escribe nada: lo pendiente espera a que el SDK
/// renueve y a la próxima apertura.
///
/// El token de renovación solo se copia si la app lo tiene; si no, queda el
/// que ya estaba guardado.
Future<bool> handOffSessionToWorker({
  required String? accessToken,
  required String? refreshToken,
  required DateTime? expiresAt,
  DateTime Function()? now,
}) async {
  if (accessToken == null || accessToken.isEmpty || expiresAt == null) {
    return false;
  }
  final clock = now ?? DateTime.now;
  if (!clock().isBefore(expiresAt)) return false;

  final stored = await WorkerAuthStorage.getCredentials();
  // Sin credenciales (usuario sin sesión guardada) el worker no puede subir.
  if (stored == null) return false;

  await WorkerAuthStorage.updateTokens(
    accessToken: accessToken,
    refreshToken: (refreshToken != null && refreshToken.isNotEmpty)
        ? refreshToken
        : stored.refreshToken,
    expiresAt: expiresAt,
  );
  return true;
}

/// Pide la tarea de subida inmediata si hay algo pendiente y la sesión vive.
///
/// Se llama al abrir la app en frío y al volver a primer plano. Es seguro
/// llamarla seguido: las llamadas que llegan mientras otra está en curso se
/// juntan en una sola, y la tarea inmediata ya usa la política `keep`, así que
/// no se acumulan tareas.
class SyncTrigger {
  SyncTrigger({
    required Future<bool> Function() hasPendingWork,
    required Future<bool> Function() hasLiveSession,
    required Future<void> Function() scheduleImmediateSync,
    LoggerPort logger = const NullLogger(),
  }) : _hasPendingWork = hasPendingWork,
       _hasLiveSession = hasLiveSession,
       _scheduleImmediateSync = scheduleImmediateSync,
       _logger = logger;

  final Future<bool> Function() _hasPendingWork;
  final Future<bool> Function() _hasLiveSession;
  final Future<void> Function() _scheduleImmediateSync;
  final LoggerPort _logger;

  Future<bool>? _inFlight;

  /// Registra la tarea inmediata si corresponde. Devuelve `true` si la
  /// registró. Nunca lanza: un fallo se loguea y la próxima llamada reintenta.
  Future<bool> requestIfPending(String reason) {
    final running = _inFlight;
    if (running != null) return running;

    final future = _run(reason).whenComplete(() => _inFlight = null);
    _inFlight = future;
    return future;
  }

  Future<bool> _run(String reason) async {
    try {
      if (!await _hasPendingWork()) {
        _logger.debug('Sync trigger: nothing pending', ctx: {'reason': reason});
        return false;
      }
      if (!await _hasLiveSession()) {
        _logger.info(
          'Sync trigger: pending items but no live session',
          ctx: {'reason': reason},
        );
        return false;
      }
      await _scheduleImmediateSync();
      _logger.info(
        'Sync trigger: immediate sync requested',
        ctx: {'reason': reason, 'event': 'sync_trigger_scheduled'},
      );
      return true;
    } catch (e, st) {
      _logger.warn(
        'Sync trigger failed',
        ctx: {'reason': reason, 'error': e.toString(), 'stack': st.toString()},
      );
      return false;
    }
  }
}
