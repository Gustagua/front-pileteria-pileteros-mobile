// test/domain/core/result_test.dart
//
// Tests unitarios para Result<T,E> y los Failure subclasses.
// Verifica éxito/fallo, transformaciones y guards.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/core/retry_policy.dart';

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // Result – predicados
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Result isSuccess / isFailure', () {
    test('Success retorna isSuccess=true e isFailure=false', () {
      const result = Result<int, ValidationFailure>.success(42);

      expect(result.isSuccess, isTrue);
      expect(result.isFailure, isFalse);
    });

    test('Fail retorna isSuccess=false e isFailure=true', () {
      const result = Result<int, ValidationFailure>.failure(
        ValidationFailure(message: 'campo requerido'),
      );

      expect(result.isSuccess, isFalse);
      expect(result.isFailure, isTrue);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Result – accessors y guards
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Result value / error accessors', () {
    test('value retorna datos en Success', () {
      const result = Result<String, ValidationFailure>.success('hola');
      expect(result.value, equals('hola'));
    });

    test('value lanza StateError en Fail', () {
      const result = Result<String, ValidationFailure>.failure(
        ValidationFailure(message: 'error'),
      );
      expect(() => result.value, throwsStateError);
    });

    test('error retorna Failure en Fail', () {
      const failure = ValidationFailure(message: 'campo requerido');
      const result = Result<String, ValidationFailure>.failure(failure);
      expect(result.error, equals(failure));
    });

    test('error lanza StateError en Success', () {
      const result = Result<String, ValidationFailure>.success('ok');
      expect(() => result.error, throwsStateError);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Result – when
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Result when', () {
    test('when llama success callback en Success', () {
      const result = Result<int, Failure>.success(10);
      final out = result.when(
        success: (v) => 'got $v',
        failure: (_) => 'fail',
      );
      expect(out, equals('got 10'));
    });

    test('when llama failure callback en Fail', () {
      const result = Result<int, Failure>.failure(
        NetworkFailure(message: 'sin red'),
      );
      final out = result.when(
        success: (_) => 'ok',
        failure: (e) => 'error: ${e.message}',
      );
      expect(out, equals('error: sin red'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Result – map
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Result map', () {
    test('map transforma el valor en Success', () {
      const result = Result<int, Failure>.success(5);
      final mapped = result.map((v) => v * 2);

      expect(mapped.isSuccess, isTrue);
      expect(mapped.value, equals(10));
    });

    test('map preserva el error en Fail sin ejecutar transform', () {
      var callCount = 0;
      const result = Result<int, Failure>.failure(
        NetworkFailure(message: 'error'),
      );
      final mapped = result.map((v) {
        callCount++;
        return v * 2;
      });

      expect(mapped.isFailure, isTrue);
      expect(callCount, equals(0));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Result – flatMap
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Result flatMap', () {
    test('flatMap encadena operaciones exitosas', () {
      const result = Result<int, Failure>.success(3);
      final chained = result.flatMap(
        (v) => Result.success(v * 10),
      );

      expect(chained.isSuccess, isTrue);
      expect(chained.value, equals(30));
    });

    test('flatMap propaga fallo del primer resultado', () {
      var callCount = 0;
      const result = Result<int, Failure>.failure(
        ServerFailure(message: 'fallo server'),
      );
      final chained = result.flatMap((v) {
        callCount++;
        return Result.success(v * 10);
      });

      expect(chained.isFailure, isTrue);
      expect(callCount, equals(0));
    });

    test('flatMap propaga fallo retornado por transform', () {
      const result = Result<int, Failure>.success(5);
      final chained = result.flatMap<String>(
        (_) => const Result.failure(ValidationFailure(message: 'inválido')),
      );

      expect(chained.isFailure, isTrue);
      expect(chained.error, isA<ValidationFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Result – getOrElse
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Result getOrElse', () {
    test('getOrElse retorna valor en Success', () {
      const result = Result<int, Failure>.success(7);
      expect(result.getOrElse(() => 0), equals(7));
    });

    test('getOrElse retorna default en Fail', () {
      const result = Result<int, Failure>.failure(
        NetworkFailure(message: 'sin red'),
      );
      expect(result.getOrElse(() => -1), equals(-1));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Result – igualdad
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Result equality', () {
    test('dos Success con el mismo valor son iguales', () {
      const a = Result<int, Failure>.success(42);
      const b = Result<int, Failure>.success(42);
      expect(a, equals(b));
    });

    test('dos Success con distinto valor no son iguales', () {
      const a = Result<int, Failure>.success(1);
      const b = Result<int, Failure>.success(2);
      expect(a, isNot(equals(b)));
    });

    test('Success y Fail no son iguales', () {
      const a = Result<int, Failure>.success(1);
      const b = Result<int, Failure>.failure(NetworkFailure());
      expect(a, isNot(equals(b)));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Failure subclasses – isTransient
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Failure isTransient', () {
    test('NetworkFailure es transient', () {
      expect(const NetworkFailure().isTransient, isTrue);
    });

    test('NetworkFailure con isTimeout es transient', () {
      expect(const NetworkFailure(isTimeout: true).isTransient, isTrue);
    });

    test('ServerFailure es transient', () {
      expect(const ServerFailure().isTransient, isTrue);
    });

    test('AuthFailure con token expirado es transient', () {
      expect(
        const AuthFailure(isExpiredToken: true).isTransient,
        isTrue,
      );
    });

    test('AuthFailure sin token expirado NO es transient', () {
      expect(const AuthFailure().isTransient, isFalse);
    });

    test('ConflictFailure NO es transient', () {
      expect(const ConflictFailure().isTransient, isFalse);
    });

    test('ValidationFailure NO es transient', () {
      expect(
        const ValidationFailure(message: 'campo requerido').isTransient,
        isFalse,
      );
    });

    test('NotFoundFailure NO es transient', () {
      expect(const NotFoundFailure().isTransient, isFalse);
    });

    test('CacheFailure NO es transient', () {
      expect(const CacheFailure().isTransient, isFalse);
    });

    test('UnexpectedFailure es transient (reintentar por seguridad)', () {
      expect(const UnexpectedFailure().isTransient, isTrue);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // ConflictFailure – treatAsSuccess
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] Failure ConflictFailure', () {
    test('treatAsSuccess siempre es true', () {
      expect(const ConflictFailure().treatAsSuccess, isTrue);
    });

    test('existingResourceId es accesible', () {
      const f = ConflictFailure(existingResourceId: 'server_123');
      expect(f.existingResourceId, equals('server_123'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // HttpStatusToFailure – extensión
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] HttpStatusToFailure toFailure extension', () {
    test('400 → ValidationFailure', () {
      expect(400.toFailure(), isA<ValidationFailure>());
    });

    test('401 → AuthFailure con isExpiredToken=true', () {
      final f = 401.toFailure();
      expect(f, isA<AuthFailure>());
      expect((f as AuthFailure).isExpiredToken, isTrue);
    });

    test('403 → AuthFailure con isExpiredToken=false', () {
      final f = 403.toFailure();
      expect(f, isA<AuthFailure>());
      expect((f as AuthFailure).isExpiredToken, isFalse);
    });

    test('404 → NotFoundFailure', () {
      expect(404.toFailure(), isA<NotFoundFailure>());
    });

    test('409 → ConflictFailure', () {
      expect(409.toFailure(), isA<ConflictFailure>());
    });

    test('500 → ServerFailure con statusCode=500', () {
      final f = 500.toFailure();
      expect(f, isA<ServerFailure>());
      expect((f as ServerFailure).statusCode, equals(500));
    });

    test('503 → ServerFailure con statusCode=503', () {
      final f = 503.toFailure();
      expect(f, isA<ServerFailure>());
      expect((f as ServerFailure).statusCode, equals(503));
    });

    test('999 → UnexpectedFailure', () {
      expect(999.toFailure(), isA<UnexpectedFailure>());
    });

    test('toFailure acepta mensaje personalizado', () {
      final f = 404.toFailure(message: 'Recurso X no encontrado');
      expect(f.message, equals('Recurso X no encontrado'));
    });
  });
}
