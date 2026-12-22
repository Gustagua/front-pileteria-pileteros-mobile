import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

import '../../../domain/core/result.dart';
import '../../../domain/repositories/auth_repository.dart';
import '../../../domain/services/pending_uploads.dart';
import '../../../domain/services/push_token_unregistrar.dart';

/// Qué pasó al pedir cerrar sesión (o al preguntar si se puede).
sealed class SignOutOutcome {
  const SignOutOutcome();
}

/// Se puede cerrar sesión: no queda nada sin enviar. Solo lo devuelve
/// [RequestSignOutUseCase.check].
final class SignOutAllowed extends SignOutOutcome {
  const SignOutAllowed();
}

/// La sesión se cerró.
final class SignedOut extends SignOutOutcome {
  const SignedOut();
}

/// No se puede cerrar sesión: quedan reportes o fotos sin enviar (decisión de
/// Cristian, 18/12/2026, P-06). No se tocó nada.
final class SignOutBlockedByPending extends SignOutOutcome {
  const SignOutBlockedByPending(this.pending);

  final PendingUploads pending;
}

/// No se pudo saber si queda algo sin enviar. Ante la duda se bloquea: cerrar
/// sesión sin saberlo podría dejar datos del piletero a nombre de otro.
final class SignOutPendingUnknown extends SignOutOutcome {
  const SignOutPendingUnknown();
}

/// Se podía cerrar, pero cerrar la sesión falló. La sesión sigue abierta.
final class SignOutFailed extends SignOutOutcome {
  const SignOutFailed(this.failure);

  final Failure failure;
}

/// Cerrar sesión con lo que haya pendiente (SYNC-27, D-13).
///
/// Orden, y por qué:
/// 1. **Mira lo pendiente.** Si queda algo sin enviar, no cierra: lo pendiente
///    es del usuario que está y nunca debe salir a nombre de otro.
/// 2. **Da de baja el token de notificaciones** con la sesión todavía viva (sin
///    sesión, el servidor no sabe de quién es). Si no se puede (sin red), el
///    cierre sigue: se deja escrito en el log.
/// 3. **Cierra la sesión.**
class RequestSignOutUseCase {
  RequestSignOutUseCase({
    required AuthRepository authRepository,
    required PendingUploadsReader pendingUploads,
    required PushTokenUnregistrar pushTokens,
    LoggerPort logger = const NullLogger(),
  })  : _authRepository = authRepository,
        _pendingUploads = pendingUploads,
        _pushTokens = pushTokens,
        _logger = logger;

  final AuthRepository _authRepository;
  final PendingUploadsReader _pendingUploads;
  final PushTokenUnregistrar _pushTokens;
  final LoggerPort _logger;

  /// Pregunta si se puede cerrar sesión, sin cerrarla. Devuelve
  /// [SignOutAllowed], [SignOutBlockedByPending] o [SignOutPendingUnknown].
  Future<SignOutOutcome> check() async {
    final PendingUploads pending;
    try {
      pending = await _pendingUploads.read();
    } catch (e, st) {
      _logger.error(
        'Cerrar sesión: no se pudo leer lo pendiente',
        exception: e,
        stackTrace: st,
        ctx: {'event': 'sign_out_pending_unreadable'},
      );
      return const SignOutPendingUnknown();
    }
    if (pending.isNotEmpty) {
      _logger.info('Cerrar sesión bloqueado por pendientes', ctx: {
        'event': 'sign_out_blocked',
        'reports': pending.reports,
        'photos': pending.photos,
      });
      return SignOutBlockedByPending(pending);
    }
    return const SignOutAllowed();
  }

  /// Cierra la sesión si no queda nada sin enviar.
  Future<SignOutOutcome> call() async {
    final checked = await check();
    if (checked is! SignOutAllowed) return checked;

    var tokenUnregistered = false;
    try {
      tokenUnregistered = await _pushTokens.unregister();
    } catch (e) {
      _logger.warn('Cerrar sesión: falló la baja del token', ctx: {
        'error': e.toString(),
      });
    }
    if (!tokenUnregistered) {
      _logger.warn(
        'Cerrar sesión: el token de notificaciones no se pudo dar de baja',
        ctx: {'event': 'sign_out_push_token_not_unregistered'},
      );
    }

    final result = await _authRepository.signOut();
    return result.when<SignOutOutcome>(
      success: (_) => const SignedOut(),
      failure: SignOutFailed.new,
    );
  }
}
