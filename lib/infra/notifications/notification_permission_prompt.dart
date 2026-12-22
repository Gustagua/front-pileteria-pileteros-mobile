import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

// lib/infra/notifications/notification_permission_prompt.dart
//
// Permiso de notificaciones (Android 13+): se pide UNA sola vez, después de
// explicarle al piletero para qué. Sin el permiso el servicio de envío
// funciona, pero la notificación no se ve (sync-mobile.md §5.11).

/// Lo que la plataforma sabe del permiso.
abstract interface class NotificationPermissionGateway {
  Future<bool> isGranted();

  /// Muestra el diálogo del sistema. Devuelve true si lo concedieron.
  Future<bool> request();
}

/// Memoria de «ya se lo pedimos»: sobrevive a los reinicios de la app.
abstract interface class NotificationPermissionMemory {
  Future<bool> wasAsked();
  Future<void> markAsked();
}

enum NotificationPermissionOutcome {
  /// Ya estaba concedido: no se explica ni se pide nada.
  alreadyGranted,

  /// Se explicó, se pidió y lo concedieron.
  granted,

  /// Se explicó y se pidió, y lo negaron (o no quiso verlo).
  denied,

  /// Ya se le había pedido antes: no se insiste.
  alreadyAsked,
}

class NotificationPermissionPrompt {
  NotificationPermissionPrompt({
    required NotificationPermissionGateway gateway,
    required NotificationPermissionMemory memory,
    LoggerPort logger = const NullLogger(),
  }) : _gateway = gateway,
       _memory = memory,
       _logger = logger;

  final NotificationPermissionGateway _gateway;
  final NotificationPermissionMemory _memory;
  final LoggerPort _logger;

  Future<NotificationPermissionOutcome>? _inFlight;

  /// Pide el permiso si todavía no se pidió. [explain] muestra la explicación
  /// y devuelve true si el piletero quiere seguir; si devuelve false, no se
  /// abre el diálogo del sistema (y no se vuelve a preguntar).
  ///
  /// Dos llamadas seguidas comparten la misma consulta: la explicación se
  /// muestra una sola vez.
  Future<NotificationPermissionOutcome> ensureAsked({
    required Future<bool> Function() explain,
  }) => _inFlight ??= _run(explain).whenComplete(() => _inFlight = null);

  Future<NotificationPermissionOutcome> _run(
    Future<bool> Function() explain,
  ) async {
    try {
      if (await _gateway.isGranted()) {
        return NotificationPermissionOutcome.alreadyGranted;
      }
      if (await _memory.wasAsked()) {
        return NotificationPermissionOutcome.alreadyAsked;
      }
      // Se marca antes de preguntar: si la app muere en medio del diálogo, no
      // se le vuelve a insistir en la próxima apertura.
      await _memory.markAsked();
      final wantsToContinue = await explain();
      if (!wantsToContinue) return NotificationPermissionOutcome.denied;
      final granted = await _gateway.request();
      return granted
          ? NotificationPermissionOutcome.granted
          : NotificationPermissionOutcome.denied;
    } catch (e) {
      // Sin permiso la app funciona igual: nunca debe fallar por esto.
      _logger.warn(
        'No se pudo pedir el permiso de notificaciones',
        ctx: {'event': 'notification_permission_failed', 'error': e.toString()},
      );
      return NotificationPermissionOutcome.denied;
    }
  }
}
