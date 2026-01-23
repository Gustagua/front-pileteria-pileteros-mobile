// test/domain/core/retry_policy_test.dart
//
// Suite de tests para UploadRetryPolicy.
// Verifica la lógica de decisiones de reintento y cálculo de backoff.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg_mobile/domain/core/result.dart';
import 'package:gpg_mobile/domain/core/retry_policy.dart';

void main() {
  // ════════════════════════════════════════════════════════════════════════════
  // RETRY DECISIONS
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] RetryDecision types', () {
    test('RetryAfter contiene el delay', () {
      const decision = RetryDecision.retryAfter(Duration(seconds: 30));
      
      expect(decision, isA<RetryAfter>());
      expect((decision as RetryAfter).delay.inSeconds, 30);
    });

    test('AbortRetry contiene la razón', () {
      const decision = RetryDecision.abort('Invalid data');
      
      expect(decision, isA<AbortRetry>());
      expect((decision as AbortRetry).reason, 'Invalid data');
    });

    test('TreatAsSuccess puede contener ID existente', () {
      const decision = RetryDecision.treatAsSuccess(existingId: 'server_123');
      
      expect(decision, isA<TreatAsSuccess>());
      expect((decision as TreatAsSuccess).existingId, 'server_123');
    });

    test('RefreshSession es singleton const', () {
      const d1 = RetryDecision.refreshSession();
      const d2 = RetryDecision.refreshSession();
      
      expect(identical(d1, d2), isTrue);
    });

    test('RetryUntilConnected contiene el delay', () {
      const decision = RetryDecision.retryUntilConnected(Duration(minutes: 1));
      
      expect(decision, isA<RetryUntilConnected>());
      expect((decision as RetryUntilConnected).delay.inMinutes, 1);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // POLICY CONFIGURATION
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] Policy Configuration', () {
    test('Default policy tiene valores sensatos', () {
      const policy = UploadRetryPolicy();
      
      expect(policy.baseDelay.inSeconds, 30);
      expect(policy.maxDelay.inMinutes, 15);
      expect(policy.jitterPercent, 0.1);
    });

    test('Policy acepta configuración custom', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 10),
        maxDelay: Duration(minutes: 5),
        jitterPercent: 0.2,
      );
      
      expect(policy.baseDelay.inSeconds, 10);
      expect(policy.maxDelay.inMinutes, 5);
      expect(policy.jitterPercent, 0.2);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // NETWORK FAILURES - REINTENTAR INDEFINIDAMENTE
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] NetworkFailure decisions', () {
    const policy = UploadRetryPolicy();

    test('NetworkFailure siempre retorna RetryUntilConnected', () {
      const failure = NetworkFailure(message: 'No connection');
      
      for (var attempt = 0; attempt < 100; attempt++) {
        final decision = policy.decide(attempt, failure);
        expect(decision, isA<RetryUntilConnected>());
      }
    });

    test('NetworkFailure con timeout también reintenta indefinidamente', () {
      const failure = NetworkFailure(message: 'Timeout', isTimeout: true);
      
      final decision = policy.decide(50, failure);
      
      expect(decision, isA<RetryUntilConnected>());
    });

    test('NetworkFailure delay aumenta con cada intento', () {
      const policy = UploadRetryPolicy(jitterPercent: 0.0);
      const failure = NetworkFailure(message: 'No connection');
      
      final delay0 = (policy.decide(0, failure) as RetryUntilConnected).delay;
      final delay1 = (policy.decide(1, failure) as RetryUntilConnected).delay;
      final delay2 = (policy.decide(2, failure) as RetryUntilConnected).delay;
      
      expect(delay1.inSeconds, greaterThan(delay0.inSeconds));
      expect(delay2.inSeconds, greaterThan(delay1.inSeconds));
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // SERVER FAILURES - REINTENTAR INDEFINIDAMENTE
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] ServerFailure decisions', () {
    const policy = UploadRetryPolicy();

    test('ServerFailure 500 reintenta indefinidamente', () {
      const failure = ServerFailure(message: 'Internal error', statusCode: 500);
      
      for (var attempt = 0; attempt < 100; attempt++) {
        final decision = policy.decide(attempt, failure);
        expect(decision, isA<RetryUntilConnected>());
      }
    });

    test('ServerFailure 502 Bad Gateway reintenta indefinidamente', () {
      const failure = ServerFailure(message: 'Bad Gateway', statusCode: 502);
      
      final decision = policy.decide(10, failure);
      
      expect(decision, isA<RetryUntilConnected>());
    });

    test('ServerFailure 503 Service Unavailable reintenta indefinidamente', () {
      const failure = ServerFailure(message: 'Service Unavailable', statusCode: 503);
      
      final decision = policy.decide(20, failure);
      
      expect(decision, isA<RetryUntilConnected>());
    });

    test('ServerFailure sin statusCode también reintenta', () {
      const failure = ServerFailure(message: 'Unknown server error');
      
      final decision = policy.decide(5, failure);
      
      expect(decision, isA<RetryUntilConnected>());
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // CONFLICT FAILURE (409) - TRATAR COMO ÉXITO
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] ConflictFailure decisions', () {
    const policy = UploadRetryPolicy();

    test('ConflictFailure retorna TreatAsSuccess', () {
      const failure = ConflictFailure(message: 'Already exists');
      
      final decision = policy.decide(0, failure);
      
      expect(decision, isA<TreatAsSuccess>());
    });

    test('ConflictFailure con existingResourceId lo propaga', () {
      const failure = ConflictFailure(
        message: 'Already exists',
        existingResourceId: 'server_456',
      );
      
      final decision = policy.decide(0, failure);
      
      expect(decision, isA<TreatAsSuccess>());
      expect((decision as TreatAsSuccess).existingId, 'server_456');
    });

    test('ConflictFailure ignorea el retry count', () {
      const failure = ConflictFailure(message: 'Duplicate');
      
      // No importa cuántos intentos, siempre es éxito
      for (var attempt in [0, 1, 5, 10, 100]) {
        final decision = policy.decide(attempt, failure);
        expect(decision, isA<TreatAsSuccess>());
      }
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // AUTH FAILURE - REFRESH O ABORTAR
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] AuthFailure decisions', () {
    const policy = UploadRetryPolicy();

    test('AuthFailure con token expirado retorna RefreshSession', () {
      const failure = AuthFailure(message: 'JWT expired', isExpiredToken: true);
      
      final decision = policy.decide(0, failure);
      
      expect(decision, isA<RefreshSession>());
    });

    test('AuthFailure sin token expirado retorna AbortRetry', () {
      const failure = AuthFailure(message: 'Invalid credentials');
      
      final decision = policy.decide(0, failure);
      
      expect(decision, isA<AbortRetry>());
    });

    test('AuthFailure abort incluye mensaje descriptivo', () {
      const failure = AuthFailure(message: 'Access denied');
      
      final decision = policy.decide(0, failure);
      
      expect((decision as AbortRetry).reason, contains('autenticación'));
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // VALIDATION FAILURE (400) - ABORTAR
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] ValidationFailure decisions', () {
    const policy = UploadRetryPolicy();

    test('ValidationFailure siempre retorna AbortRetry', () {
      const failure = ValidationFailure(message: 'Invalid data');
      
      final decision = policy.decide(0, failure);
      
      expect(decision, isA<AbortRetry>());
    });

    test('ValidationFailure no reintenta sin importar el count', () {
      const failure = ValidationFailure(message: 'Bad request', field: 'email');
      
      for (var attempt in [0, 1, 5, 10]) {
        final decision = policy.decide(attempt, failure);
        expect(decision, isA<AbortRetry>());
      }
    });

    test('ValidationFailure abort incluye mensaje original', () {
      const failure = ValidationFailure(message: 'Email inválido');
      
      final decision = policy.decide(0, failure);
      
      expect((decision as AbortRetry).reason, contains('Email inválido'));
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // NOT FOUND FAILURE (404) - ABORTAR
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] NotFoundFailure decisions', () {
    const policy = UploadRetryPolicy();

    test('NotFoundFailure siempre retorna AbortRetry', () {
      const failure = NotFoundFailure(message: 'Resource not found');
      
      final decision = policy.decide(0, failure);
      
      expect(decision, isA<AbortRetry>());
    });

    test('NotFoundFailure no tiene sentido reintentar', () {
      const failure = NotFoundFailure(message: 'Piscina no existe');
      
      final decision = policy.decide(10, failure);
      
      expect(decision, isA<AbortRetry>());
      expect((decision as AbortRetry).reason, contains('no encontrado'));
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // UNEXPECTED FAILURE - REINTENTAR CON LÍMITE
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] UnexpectedFailure decisions', () {
    const policy = UploadRetryPolicy();

    test('UnexpectedFailure retorna RetryAfter (con límite)', () {
      const failure = UnexpectedFailure(message: 'Unknown error');
      
      final decision = policy.decide(0, failure);
      
      // UnexpectedFailure usa RetryAfter, no RetryUntilConnected
      // porque tiene límite de reintentos
      expect(decision, isA<RetryAfter>());
    });

    test('UnexpectedFailure isTransient es true por defecto', () {
      const failure = UnexpectedFailure(message: 'Something went wrong');
      
      expect(failure.isTransient, isTrue);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // CACHE FAILURE - NO REINTENTAR
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] CacheFailure decisions', () {
    const policy = UploadRetryPolicy();

    test('CacheFailure retorna AbortRetry', () {
      const failure = CacheFailure(message: 'Storage full');
      
      final decision = policy.decide(0, failure);
      
      // CacheFailure no es transitorio, así que aborta
      expect(decision, isA<AbortRetry>());
    });

    test('CacheFailure isTransient es false', () {
      const failure = CacheFailure(message: 'Hive error');
      
      expect(failure.isTransient, isFalse);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // BACKOFF CALCULATION
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] Backoff Calculation', () {
    test('Backoff exponencial sin jitter', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 30),
        jitterPercent: 0.0,
      );
      
      expect(policy.calculateDelayWithJitter(0).inSeconds, 30);   // 30 * 2^0
      expect(policy.calculateDelayWithJitter(1).inSeconds, 60);   // 30 * 2^1
      expect(policy.calculateDelayWithJitter(2).inSeconds, 120);  // 30 * 2^2
      expect(policy.calculateDelayWithJitter(3).inSeconds, 240);  // 30 * 2^3
      expect(policy.calculateDelayWithJitter(4).inSeconds, 480);  // 30 * 2^4
    });

    test('Backoff respeta maxDelay', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 30),
        maxDelay: Duration(minutes: 5), // 300 segundos
        jitterPercent: 0.0,
      );
      
      // 30 * 2^4 = 480 > 300, debería ser capped
      expect(policy.calculateDelayWithJitter(4).inSeconds, 300);
      expect(policy.calculateDelayWithJitter(10).inSeconds, 300);
      expect(policy.calculateDelayWithJitter(100).inSeconds, 300);
    });

    test('Jitter agrega variación dentro del rango esperado', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 100),
        jitterPercent: 0.1, // ±10%
      );
      
      // Base sin jitter sería 100s
      // Con ±10%, debería estar entre 90s y 110s
      final delays = List.generate(100, (_) => policy.calculateDelayWithJitter(0));
      
      for (final delay in delays) {
        expect(delay.inMilliseconds, greaterThanOrEqualTo(90000));
        expect(delay.inMilliseconds, lessThanOrEqualTo(110000));
      }
    });

    test('Jitter produce valores diferentes', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 100),
        jitterPercent: 0.1,
      );
      
      final delays = List.generate(50, (_) => policy.calculateDelayWithJitter(0).inMilliseconds);
      final uniqueValues = delays.toSet();
      
      // Con 50 muestras y jitter, deberíamos tener varios valores únicos
      expect(uniqueValues.length, greaterThan(5));
    });

    test('Jitter 0% produce valores constantes', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 30),
        jitterPercent: 0.0,
      );
      
      final delays = List.generate(10, (_) => policy.calculateDelayWithJitter(0));
      
      for (final delay in delays) {
        expect(delay.inSeconds, 30);
      }
    });

    test('Base delay custom funciona', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 10),
        jitterPercent: 0.0,
      );
      
      expect(policy.calculateDelayWithJitter(0).inSeconds, 10);
      expect(policy.calculateDelayWithJitter(1).inSeconds, 20);
      expect(policy.calculateDelayWithJitter(2).inSeconds, 40);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // HTTP STATUS TO FAILURE EXTENSION
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] HttpStatusToFailure extension', () {
    test('400 retorna ValidationFailure', () {
      final failure = 400.toFailure(message: 'Bad request');
      
      expect(failure, isA<ValidationFailure>());
      expect(failure.message, 'Bad request');
    });

    test('401 retorna AuthFailure con isExpiredToken=true', () {
      final failure = 401.toFailure(message: 'Unauthorized');
      
      expect(failure, isA<AuthFailure>());
      expect((failure as AuthFailure).isExpiredToken, isTrue);
    });

    test('403 retorna AuthFailure', () {
      final failure = 403.toFailure(message: 'Forbidden');
      
      expect(failure, isA<AuthFailure>());
    });

    test('404 retorna NotFoundFailure', () {
      final failure = 404.toFailure(message: 'Not found');
      
      expect(failure, isA<NotFoundFailure>());
    });

    test('409 retorna ConflictFailure', () {
      final failure = 409.toFailure(message: 'Conflict');
      
      expect(failure, isA<ConflictFailure>());
    });

    test('500 retorna ServerFailure', () {
      final failure = 500.toFailure(message: 'Internal error');
      
      expect(failure, isA<ServerFailure>());
      expect((failure as ServerFailure).statusCode, 500);
    });

    test('502 retorna ServerFailure', () {
      final failure = 502.toFailure();
      
      expect(failure, isA<ServerFailure>());
      expect((failure as ServerFailure).statusCode, 502);
    });

    test('503 retorna ServerFailure', () {
      final failure = 503.toFailure();
      
      expect(failure, isA<ServerFailure>());
    });

    test('Códigos desconocidos retornan UnexpectedFailure', () {
      final failure = 418.toFailure(); // I'm a teapot
      
      expect(failure, isA<UnexpectedFailure>());
      expect(failure.message, contains('418'));
    });

    test('Details se propagan correctamente', () {
      final details = {'field': 'email', 'reason': 'invalid'};
      final failure = 400.toFailure(message: 'Validation', details: details);
      
      expect(failure.details, details);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // FAILURE isTransient PROPERTY
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] Failure.isTransient property', () {
    test('NetworkFailure.isTransient es true', () {
      const failure = NetworkFailure();
      expect(failure.isTransient, isTrue);
    });

    test('ServerFailure.isTransient es true', () {
      const failure = ServerFailure();
      expect(failure.isTransient, isTrue);
    });

    test('AuthFailure.isTransient depende de isExpiredToken', () {
      const expiredToken = AuthFailure(isExpiredToken: true);
      const invalidCredentials = AuthFailure(isExpiredToken: false);
      
      expect(expiredToken.isTransient, isTrue);
      expect(invalidCredentials.isTransient, isFalse);
    });

    test('ConflictFailure.isTransient es false', () {
      const failure = ConflictFailure();
      expect(failure.isTransient, isFalse);
    });

    test('ValidationFailure.isTransient es false', () {
      const failure = ValidationFailure(message: 'Invalid');
      expect(failure.isTransient, isFalse);
    });

    test('NotFoundFailure.isTransient es false', () {
      const failure = NotFoundFailure();
      expect(failure.isTransient, isFalse);
    });

    test('CacheFailure.isTransient es false', () {
      const failure = CacheFailure();
      expect(failure.isTransient, isFalse);
    });

    test('UnexpectedFailure.isTransient es true (por seguridad)', () {
      const failure = UnexpectedFailure();
      expect(failure.isTransient, isTrue);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // CONFLICT FAILURE treatAsSuccess
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] ConflictFailure.treatAsSuccess', () {
    test('treatAsSuccess es siempre true', () {
      const failure = ConflictFailure(message: 'Duplicate');
      
      expect(failure.treatAsSuccess, isTrue);
    });

    test('existingResourceId puede ser null', () {
      const failure = ConflictFailure(message: 'Already exists');
      
      expect(failure.existingResourceId, isNull);
    });

    test('existingResourceId se puede especificar', () {
      const failure = ConflictFailure(
        message: 'Duplicate',
        existingResourceId: 'abc123',
      );
      
      expect(failure.existingResourceId, 'abc123');
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // EDGE CASES
  // ════════════════════════════════════════════════════════════════════════════

  group('[VO] Edge Cases', () {
    test('Retry count muy alto no causa overflow', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 30),
        maxDelay: Duration(minutes: 15),
        jitterPercent: 0.0,
      );
      
      // Intentos extremos no deberían causar problemas
      final delay = policy.calculateDelayWithJitter(1000);
      
      expect(delay.inMinutes, 15); // Capped al máximo
    });

    test('Retry count negativo usa base delay', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 30),
        jitterPercent: 0.0,
      );
      
      // Con exponente negativo, 2^-1 = 0.5, pero Duration es int
      // Así que debería resultar en algo sensato
      final delay = policy.calculateDelayWithJitter(-1);
      
      expect(delay.inMilliseconds, greaterThan(0));
    });

    test('Jitter percent 100% no excede el doble del base', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 100),
        jitterPercent: 1.0, // ±100%
      );
      
      final delays = List.generate(100, (_) => policy.calculateDelayWithJitter(0));
      
      for (final delay in delays) {
        // Con ±100%, rango teórico es 0-200s
        expect(delay.inMilliseconds, greaterThanOrEqualTo(0));
        expect(delay.inMilliseconds, lessThanOrEqualTo(200000));
      }
    });
  });
}
