// lib/infra/sync/queue/queue_retry_policy.dart
//
// Política de reintentos genérica para todas las colas.
// Unifica la lógica de retry que antes estaba duplicada en cada processor.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/core/result.dart';

/// Decisión de qué hacer después de un error en la cola.
sealed class QueueRetryDecision {
  const QueueRetryDecision();

  /// Reintentar después de [delay].
  const factory QueueRetryDecision.retryAfter(Duration delay, String reason) =
      QueueRetryAfter;

  /// No reintentar, abortar permanentemente.
  const factory QueueRetryDecision.abort(String reason) = QueueAbort;

  /// Tratar el error como éxito (idempotencia: duplicado, ya procesado).
  const factory QueueRetryDecision.treatAsSuccess({String? existingId}) =
      QueueTreatAsSuccess;

  /// Intentar refresh de sesión y luego reintentar.
  const factory QueueRetryDecision.refreshSession(String reason) =
      QueueRefreshSession;
}

class QueueRetryAfter extends QueueRetryDecision {
  const QueueRetryAfter(this.delay, this.reason);
  final Duration delay;
  final String reason;
}

class QueueAbort extends QueueRetryDecision {
  const QueueAbort(this.reason);
  final String reason;
}

class QueueTreatAsSuccess extends QueueRetryDecision {
  const QueueTreatAsSuccess({this.existingId});
  final String? existingId;
}

class QueueRefreshSession extends QueueRetryDecision {
  const QueueRefreshSession(this.reason);
  final String reason;
}

/// El servidor respondió «sesión vencida» (401, `PGRST301`, `PGRST303` o el 401
/// de `sign-upload`).
///
/// No es un fallo del trabajo: la política lo traduce a
/// [QueueRetryDecision.refreshSession], y el ítem vuelve a `pending` sin
/// gastar intentos y sin pasar a `failed`, tenga o no fallas de red previas.
class SessionExpiredException implements Exception {
  const SessionExpiredException(this.reason);

  final String reason;

  @override
  String toString() => 'SessionExpiredException: $reason';
}

/// Política de reintentos unificada para todas las colas.
///
/// ## Filosofía
///
/// | Tipo de Error | Acción | Razón |
/// |---------------|--------|-------|
/// | Sin conexión (SocketException, timeout) | Reintentar indefinidamente | El usuario puede estar offline |
/// | Servidor caído (5xx) | Reintentar indefinidamente | El servidor volverá |
/// | Duplicado (409, 23505) | Éxito | Idempotencia OK |
/// | Auth expirado (401) | Refresh + retry | Token puede renovarse |
/// | Datos inválidos (400, 422) | Abortar | Los datos no cambiarán |
/// | No encontrado (404) | Abortar | El recurso no existe |
/// | FK violation (23503) | Abortar | Datos inconsistentes |
///
/// ## Uso
///
/// ```dart
/// final policy = QueueRetryPolicy.standard;
/// final decision = policy.decideFromException(e, retryCount);
///
/// switch (decision) {
///   case QueueRetryAfter(:final delay):
///     await updateItemStatus(item, QueueStatus.retrying, nextRetryAt: now.add(delay));
///   case QueueAbort(:final reason):
///     await updateItemStatus(item, QueueStatus.failed, error: reason);
///   case QueueTreatAsSuccess():
///     await markCompleted(item);
///   case QueueRefreshSession():
///     await refreshAuth();
///     return processItem(item); // Reintentar
/// }
/// ```
class QueueRetryPolicy {
  const QueueRetryPolicy({
    this.baseDelay = const Duration(seconds: 30),
    this.maxDelay = const Duration(minutes: 15),
    this.jitterPercent = 0.1,
    this.maxRetries = 5,
    this.unlimitedRetryForNetwork = true,
  });

  /// Política estándar para la mayoría de las colas.
  static const standard = QueueRetryPolicy();

  /// Política para operaciones de baja prioridad (notificaciones).
  /// Menos reintentos, delays más largos.
  static const lowPriority = QueueRetryPolicy(
    baseDelay: Duration(seconds: 60),
    maxRetries: 3,
  );

  /// Política para operaciones críticas (reportes).
  /// Sin límite de reintentos.
  static const critical = QueueRetryPolicy(
    maxRetries: -1, // -1 = sin límite
  );

  final Duration baseDelay;
  final Duration maxDelay;
  final double jitterPercent;

  /// Número máximo de reintentos.
  /// -1 significa reintentar indefinidamente.
  final int maxRetries;

  /// Si true, errores de red se reintentan sin límite.
  final bool unlimitedRetryForNetwork;

  /// Decide qué hacer con una excepción.
  ///
  /// Este es el método principal que deben usar los processors.
  /// Clasifica la excepción y retorna la decisión apropiada.
  QueueRetryDecision decideFromException(Object exception, int retryCount) {
    // 0. Sesión vencida (ya clasificada por quien la detectó).
    if (exception is SessionExpiredException) {
      return QueueRefreshSession(exception.reason);
    }

    // 1. SocketException = sin conexión
    if (exception is SocketException) {
      return _retryForNetwork(retryCount, 'Sin conexión: ${exception.message}');
    }

    // 2. TimeoutException = timeout
    if (exception is TimeoutException) {
      return _retryForNetwork(retryCount, 'Timeout');
    }

    // 3. PostgrestException = errores de Supabase/Postgres
    if (exception is PostgrestException) {
      return _decideFromPostgrest(exception, retryCount);
    }

    // 4. StorageException = errores de Supabase Storage
    if (exception is StorageException) {
      return _decideFromStorage(exception, retryCount);
    }

    // 5. AuthException = errores de autenticación
    if (exception is AuthException) {
      return _decideFromAuth(exception, retryCount);
    }

    // 6. Failure (nuestro tipo) = ya clasificado
    if (exception is Failure) {
      return _decideFromFailure(exception, retryCount);
    }

    // 7. Cualquier otro error = transitorio por defecto
    // (preferimos reintentar a perder datos)
    return _retryTransient(retryCount, exception.toString());
  }

  // ════════════════════════════════════════════════════════════════════════════
  // CLASIFICACIÓN DE ERRORES
  // ════════════════════════════════════════════════════════════════════════════

  QueueRetryDecision _decideFromPostgrest(
    PostgrestException e,
    int retryCount,
  ) {
    final code = e.code ?? '';
    final message = e.message.toLowerCase();

    // Duplicado = éxito (idempotencia)
    // 23505 = unique_violation en Postgres
    if (code == '23505' ||
        code == '409' ||
        message.contains('duplicate') ||
        message.contains('already exists')) {
      return const QueueTreatAsSuccess();
    }

    // FK violation = datos inválidos (la referencia no existe)
    // 23503 = foreign_key_violation
    // 23514 = check_violation (constraints o triggers BEFORE INSERT)
    if (code == '23503' || code == '23514') {
      return QueueAbort('Datos inválidos ($code): ${e.message}');
    }

    // Sesión vencida: 401 y los dos códigos de PostgREST para un JWT vencido o
    // inválido (`PGRST301` y, en las versiones nuevas, `PGRST303`).
    if (code == '401' ||
        code == 'PGRST301' ||
        code == 'PGRST303' ||
        message.contains('jwt expired')) {
      return const QueueRefreshSession('Token expirado');
    }

    // Errores de cliente (permanentes)
    if (code == '400' || code == '404' || code == '422') {
      return QueueAbort('Error de datos ($code): ${e.message}');
    }

    // Errores de servidor (transitorios)
    if (code.startsWith('5')) {
      return _retryForNetwork(retryCount, 'Error servidor: ${e.message}');
    }

    // Cualquier otro = transitorio
    return _retryTransient(retryCount, e.message);
  }

  QueueRetryDecision _decideFromStorage(StorageException e, int retryCount) {
    final statusCode = int.tryParse(e.statusCode ?? '') ?? 0;
    final message = e.message.toLowerCase();

    // Rate limit
    if (statusCode == 429) {
      return _retryTransient(retryCount, 'Rate limit');
    }

    // Errores de servidor
    if (statusCode >= 500) {
      return _retryForNetwork(retryCount, 'Storage error: ${e.message}');
    }

    // Auth
    if (statusCode == 401 || statusCode == 403) {
      return const QueueRefreshSession('Storage auth error');
    }

    // Errores de red en mensaje
    if (message.contains('network') ||
        message.contains('connection') ||
        message.contains('timeout')) {
      return _retryForNetwork(retryCount, 'Storage network error');
    }

    // Payload muy grande
    if (statusCode == 413) {
      return const QueueAbort('Archivo muy grande');
    }

    // Formato no soportado
    if (statusCode == 415) {
      return const QueueAbort('Formato no soportado');
    }

    // Otros 4xx = permanentes
    if (statusCode >= 400 && statusCode < 500) {
      return QueueAbort('Storage error ($statusCode): ${e.message}');
    }

    // Default = transitorio
    return _retryTransient(retryCount, e.message);
  }

  QueueRetryDecision _decideFromAuth(AuthException e, int retryCount) {
    final message = e.message.toLowerCase();

    // Token expirado = refresh
    if (message.contains('expired') ||
        message.contains('invalid') ||
        message.contains('jwt')) {
      return const QueueRefreshSession('Auth token expirado');
    }

    // Otros errores de auth = abortar
    return QueueAbort('Auth error: ${e.message}');
  }

  QueueRetryDecision _decideFromFailure(Failure failure, int retryCount) {
    // Conflict = éxito
    if (failure is ConflictFailure) {
      return QueueTreatAsSuccess(existingId: failure.existingResourceId);
    }

    // Validación = permanente
    if (failure is ValidationFailure) {
      return QueueAbort('Validación: ${failure.message}');
    }

    // Not found = permanente
    if (failure is NotFoundFailure) {
      return QueueAbort('No encontrado: ${failure.message}');
    }

    // Auth = refresh
    if (failure is AuthFailure && failure.isExpiredToken) {
      return const QueueRefreshSession('Token expirado');
    }

    // Network = reintentar
    if (failure is NetworkFailure) {
      return _retryForNetwork(retryCount, failure.message);
    }

    // Server = reintentar
    if (failure is ServerFailure) {
      return _retryForNetwork(retryCount, failure.message);
    }

    // Transitorio = reintentar
    if (failure.isTransient) {
      return _retryTransient(retryCount, failure.message);
    }

    // Default = abortar
    return QueueAbort(failure.message);
  }

  // ════════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ════════════════════════════════════════════════════════════════════════════

  /// Reintentar para errores de red (potencialmente indefinido).
  QueueRetryDecision _retryForNetwork(int retryCount, String reason) {
    if (unlimitedRetryForNetwork) {
      // Sin límite para errores de red
      final delay = calculateDelayWithJitter(retryCount);
      return QueueRetryAfter(delay, reason);
    }
    return _retryTransient(retryCount, reason);
  }

  /// Reintentar para errores transitorios (con límite).
  QueueRetryDecision _retryTransient(int retryCount, String reason) {
    if (maxRetries >= 0 && retryCount >= maxRetries) {
      return QueueAbort('Max reintentos ($maxRetries): $reason');
    }
    final delay = calculateDelayWithJitter(retryCount);
    return QueueRetryAfter(delay, reason);
  }

  /// Calcula el delay con backoff exponencial y jitter.
  Duration calculateDelayWithJitter(int retryCount) {
    // Proteger contra valores negativos
    final safeRetryCount = retryCount < 0 ? 0 : retryCount;

    // Limitar exponente para evitar overflow
    final clampedRetryCount = safeRetryCount > 20 ? 20 : safeRetryCount;

    // Backoff exponencial: 30s, 60s, 120s, 240s...
    final multiplier = pow(2, clampedRetryCount).toInt();
    final exponentialMillis = baseDelay.inMilliseconds * multiplier;

    // Cap al máximo
    final cappedMillis = exponentialMillis > maxDelay.inMilliseconds
        ? maxDelay.inMilliseconds
        : exponentialMillis;

    // Jitter ±10%
    final jitterRange = cappedMillis * jitterPercent;
    final jitter = (Random().nextDouble() * 2 - 1) * jitterRange;

    return Duration(milliseconds: cappedMillis + jitter.round());
  }
}
