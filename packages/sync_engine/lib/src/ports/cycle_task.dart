import 'trigger_port.dart';

/// Lo que el ciclo corre **después de subir**, con los mismos disparadores.
///
/// Es el lugar de la bajada de catálogos (SYNC-28): la subida va primero y,
/// cuando salió bien, el motor le da el turno a quien baja. El paquete no sabe
/// qué se baja: solo ofrece el momento y la cuenta de quién lo pide.
///
/// Reglas del contrato:
/// - Se llama **una vez por ciclo**, con el usuario actual y el disparo que
///   arrancó el ciclo. Decidir si hace falta (por ejemplo, «hace menos de 5
///   minutos que bajé») es cosa de la tarea: el motor la llama siempre.
/// - Solo se llama si el ciclo subió sin cortarse: no corre con la subida
///   frenada por un 429, sin sesión, sin red ni con el motor cortado.
/// - Un error de la tarea **no corta el ciclo ni cambia lo que se subió**: se
///   informa por `SyncEngine.onError` y el ciclo termina igual.
/// - Mientras corre, el ciclo sigue «en curso» (un disparo que llega queda
///   anotado y corre otro al terminar).
abstract interface class SyncCycleTask {
  Future<void> run(SyncCycleContext context);
}

/// Lo que recibe una [SyncCycleTask].
final class SyncCycleContext {
  const SyncCycleContext({required this.ownerId, required this.reason});

  /// El usuario con sesión cuando terminó la subida.
  final String ownerId;

  /// Qué despertó el ciclo. `manual` y `sessionChanged` son pedidos de que
  /// pase algo ya: la tarea no debería saltearse por «hace poco que corrí».
  final SyncTriggerReason reason;

  /// Si quien pidió el ciclo espera ya el resultado (el botón «Sincronizar
  /// ahora» o una sesión recién iniciada).
  bool get isUrgent =>
      reason == SyncTriggerReason.manual ||
      reason == SyncTriggerReason.sessionChanged;
}
