/// Clase sellada para representar éxito o fallo de operaciones.
///
/// Uso:
/// ```dart
/// final result = await useCase.execute(params);
/// result.when(
///   success: (data) => print('Éxito: $data'),
///   failure: (error) => print('Error: ${error.message}'),
/// );
/// ```
sealed class Result<T, E extends Failure> {
  const Result();

  /// Crea un resultado exitoso.
  const factory Result.success(T data) = Success<T, E>;

  /// Crea un resultado fallido.
  const factory Result.failure(E error) = Fail<T, E>;

  /// True si es éxito.
  bool get isSuccess => this is Success<T, E>;

  /// True si es fallo.
  bool get isFailure => this is Fail<T, E>;

  /// Obtiene el valor si es éxito, lanza si es fallo.
  T get value {
    return switch (this) {
      Success<T, E>(:final data) => data,
      Fail<T, E>(:final error) =>
        throw StateError('Cannot get value from failure: ${error.message}'),
    };
  }

  /// Obtiene el error si es fallo, lanza si es éxito.
  E get error {
    return switch (this) {
      Fail<T, E>(:final error) => error,
      Success<T, E>() =>
        throw StateError('Cannot get error from success'),
    };
  }

  /// Pattern matching para manejar ambos casos.
  R when<R>({
    required R Function(T data) success,
    required R Function(E error) failure,
  }) {
    return switch (this) {
      Success<T, E>(:final data) => success(data),
      Fail<T, E>(:final error) => failure(error),
    };
  }

  /// Transforma el valor si es éxito, mantiene el error si es fallo.
  Result<R, E> map<R>(R Function(T data) transform) {
    return switch (this) {
      Success<T, E>(:final data) => Result.success(transform(data)),
      Fail<T, E>(:final error) => Result.failure(error),
    };
  }

  /// Encadena con otra operación que retorna Result.
  Result<R, E> flatMap<R>(Result<R, E> Function(T data) transform) {
    return switch (this) {
      Success<T, E>(:final data) => transform(data),
      Fail<T, E>(:final error) => Result.failure(error),
    };
  }

  /// Retorna el valor o un default si es fallo.
  T getOrElse(T Function() defaultValue) {
    return switch (this) {
      Success<T, E>(:final data) => data,
      Fail<T, E>() => defaultValue(),
    };
  }
}

/// Resultado exitoso.
final class Success<T, E extends Failure> extends Result<T, E> {
  const Success(this.data);

  final T data;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Success<T, E> && data == other.data;

  @override
  int get hashCode => data.hashCode;

  @override
  String toString() => 'Success($data)';
}

/// Resultado fallido.
final class Fail<T, E extends Failure> extends Result<T, E> {
  const Fail(this.error);

  final E error;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Fail<T, E> && error == other.error;

  @override
  int get hashCode => error.hashCode;

  @override
  String toString() => 'Failure($error)';
}

/// Base para todos los errores de dominio.
abstract class Failure {
  const Failure({
    required this.message,
    this.code,
    this.details,
  });

  final String message;
  final String? code;
  final Object? details;

  @override
  String toString() => 'Failure(message: $message, code: $code)';
}

// ════════════════════════════════════════════════════════════════════════════
// Failures comunes
// ════════════════════════════════════════════════════════════════════════════

/// Error de red (sin conexión, timeout, etc.)
class NetworkFailure extends Failure {
  const NetworkFailure({
    super.message = 'Error de conexión',
    super.code,
    super.details,
  });
}

/// Error del servidor (5xx, error en respuesta)
class ServerFailure extends Failure {
  const ServerFailure({
    super.message = 'Error del servidor',
    super.code,
    super.details,
  });
}

/// Error de autenticación
class AuthFailure extends Failure {
  const AuthFailure({
    super.message = 'Error de autenticación',
    super.code,
    super.details,
  });
}

/// Error de caché/storage local
class CacheFailure extends Failure {
  const CacheFailure({
    super.message = 'Error de almacenamiento local',
    super.code,
    super.details,
  });
}

/// Error de validación de datos
class ValidationFailure extends Failure {
  const ValidationFailure({
    required super.message,
    this.field,
    super.code,
    super.details,
  });

  final String? field;
}

/// Recurso no encontrado
class NotFoundFailure extends Failure {
  const NotFoundFailure({
    super.message = 'Recurso no encontrado',
    super.code,
    super.details,
  });
}

/// Error inesperado (catch-all)
class UnexpectedFailure extends Failure {
  const UnexpectedFailure({
    super.message = 'Error inesperado',
    super.code,
    super.details,
  });
}
