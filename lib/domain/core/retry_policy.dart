import 'dart:math';

import 'result.dart';

/// Decisión de qué hacer después de un error.
sealed class RetryDecision {
  const RetryDecision();

  /// Reintentar después de [delay].
  const factory RetryDecision.retryAfter(Duration delay) = RetryAfter;

  /// No reintentar, abortar permanentemente.
  const factory RetryDecision.abort(String reason) = AbortRetry;

  /// Tratar el error como éxito (idempotencia, 409 Conflict).
  const factory RetryDecision.treatAsSuccess({String? existingId}) =
      TreatAsSuccess;

  /// Intentar refresh de sesión y luego reintentar.
  const factory RetryDecision.refreshSession() = RefreshSession;
  
  /// Reintentar indefinidamente hasta conectividad (sin límite de intentos).
  const factory RetryDecision.retryUntilConnected(Duration delay) = 
      RetryUntilConnected;
}

class RetryAfter extends RetryDecision {
  const RetryAfter(this.delay);
  final Duration delay;
}

class AbortRetry extends RetryDecision {
  const AbortRetry(this.reason);
  final String reason;
}

class TreatAsSuccess extends RetryDecision {
  const TreatAsSuccess({this.existingId});
  final String? existingId;
}

class RefreshSession extends RetryDecision {
  const RefreshSession();
}

class RetryUntilConnected extends RetryDecision {
  const RetryUntilConnected(this.delay);
  final Duration delay;
}

/// Política de reintentos para el pipeline de upload.
///
/// Filosofía:
/// - Errores de RED → reintentar INDEFINIDAMENTE hasta conectividad
/// - Errores de SERVIDOR (5xx, Supabase caído, R2 caído) → reintentar indefinidamente
/// - Error 409 Conflict → tratar como ÉXITO (idempotencia)
/// - Error 401 → refresh token y reintentar
/// - Error 400/404 → ABORTAR (error permanente, no tiene sentido reintentar)
class UploadRetryPolicy {
  const UploadRetryPolicy({
    this.baseDelay = const Duration(seconds: 30),
    this.maxDelay = const Duration(minutes: 15),
    this.jitterPercent = 0.1,
    this.maxRetriesForPermanentErrors = 0, // No reintentar errores permanentes
  });

  final Duration baseDelay;
  final Duration maxDelay;
  final double jitterPercent;
  final int maxRetriesForPermanentErrors;

  /// Decide qué hacer con un error.
  ///
  /// [retryCount] es el número de reintentos ya realizados.
  /// [failure] es el error que ocurrió.
  RetryDecision decide(int retryCount, Failure failure) {
    // 1. Error 409 Conflict → El reporte ya existe, tratar como éxito
    if (failure is ConflictFailure) {
      return RetryDecision.treatAsSuccess(
        existingId: failure.existingResourceId,
      );
    }

    // 2. Error de validación (400) → Abortar, los datos son inválidos
    if (failure is ValidationFailure) {
      return RetryDecision.abort(
        'Error de validación: ${failure.message}',
      );
    }

    // 3. Not Found (404) → Abortar, el recurso no existe
    if (failure is NotFoundFailure) {
      return RetryDecision.abort(
        'Recurso no encontrado: ${failure.message}',
      );
    }

    // 4. Error de autenticación (401) → Refresh session
    if (failure is AuthFailure) {
      if (failure.isExpiredToken) {
        return const RetryDecision.refreshSession();
      }
      // Si no es token expirado, puede ser credenciales inválidas
      return RetryDecision.abort(
        'Error de autenticación: ${failure.message}',
      );
    }

    // 5. Error de red → Reintentar INDEFINIDAMENTE hasta conectividad
    if (failure is NetworkFailure) {
      final delay = calculateDelayWithJitter(retryCount);
      return RetryDecision.retryUntilConnected(delay);
    }

    // 6. Error de servidor (5xx, Supabase caído, R2 caído) → Reintentar indefinidamente
    if (failure is ServerFailure) {
      final delay = calculateDelayWithJitter(retryCount);
      return RetryDecision.retryUntilConnected(delay);
    }

    // 7. Error inesperado → Por seguridad, reintentar si es transitorio
    if (failure.isTransient) {
      final delay = calculateDelayWithJitter(retryCount);
      return RetryDecision.retryAfter(delay);
    }

    // 8. Cualquier otro error permanente → Abortar
    return RetryDecision.abort(
      'Error permanente: ${failure.message}',
    );
  }

  /// Calcula el delay con backoff exponencial y jitter.
  /// 
  /// Expuesto públicamente para que el queue repository pueda calcular
  /// si debe esperar antes del próximo intento.
  Duration calculateDelayWithJitter(int retryCount) {
    // Proteger contra valores negativos
    final safeRetryCount = retryCount < 0 ? 0 : retryCount;
    
    // Limitar el exponente para evitar overflow (2^30 es suficiente)
    final clampedRetryCount = safeRetryCount > 30 ? 30 : safeRetryCount;
    
    // Backoff exponencial: 30s, 60s, 120s, 240s, 480s, 960s...
    final multiplier = pow(2, clampedRetryCount).toInt();
    final exponentialMillis = baseDelay.inMilliseconds * multiplier;

    // Cap al máximo
    final cappedMillis = exponentialMillis > maxDelay.inMilliseconds 
        ? maxDelay.inMilliseconds 
        : exponentialMillis;

    // Agregar jitter para evitar thundering herd
    // jitter = ±10% del delay
    final jitterRange = cappedMillis * jitterPercent;
    final jitter = (Random().nextDouble() * 2 - 1) * jitterRange;

    return Duration(
      milliseconds: cappedMillis + jitter.round(),
    );
  }
}

/// Extensión para clasificar errores HTTP en Failures apropiados.
extension HttpStatusToFailure on int {
  /// Convierte un status code HTTP a un Failure apropiado.
  Failure toFailure({String? message, Object? details}) {
    return switch (this) {
      400 => ValidationFailure(
          message: message ?? 'Solicitud inválida',
          details: details,
        ),
      401 => AuthFailure(
          message: message ?? 'No autorizado',
          isExpiredToken: true,
          details: details,
        ),
      403 => AuthFailure(
          message: message ?? 'Acceso denegado',
          details: details,
        ),
      404 => NotFoundFailure(
          message: message ?? 'No encontrado',
          details: details,
        ),
      409 => ConflictFailure(
          message: message ?? 'El recurso ya existe',
          details: details,
        ),
      >= 500 && < 600 => ServerFailure(
          message: message ?? 'Error del servidor',
          statusCode: this,
          details: details,
        ),
      _ => UnexpectedFailure(
          message: message ?? 'Error HTTP $this',
          details: details,
        ),
    };
  }
}
