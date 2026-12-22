/// Link con el que se puede leer una foto, y hasta cuándo sirve.
class SignedPhotoUrl {
  const SignedPhotoUrl({required this.url, this.expiresAt});

  final String url;

  /// Momento en que el link deja de servir; `null` si no vence.
  final DateTime? expiresAt;
}

/// El servidor no entregó el link de una foto.
///
/// [code] es el `codigo` estable del servidor (`sin_acceso`, `sin_sesion`,
/// `no_encontrada`, …) o uno de la app (`sin_conexion`, `respuesta_invalida`,
/// `foto_sin_id`). Se clasifica por el código, no por el texto.
class PhotoUrlException implements Exception {
  const PhotoUrlException(this.code, {this.status, this.retryable = false});

  final String code;

  /// Estado HTTP de la respuesta, si la hubo.
  final int? status;

  /// Si otro intento más tarde puede salir bien.
  final bool retryable;

  @override
  String toString() =>
      'PhotoUrlException($code${status != null ? ', $status' : ''})';
}

/// Pide al servidor el link de lectura de una foto (ADR-009): quién puede ver
/// cada foto lo decide el servidor, según la RLS del reporte.
abstract interface class PhotoUrlSigner {
  /// [photoId] es `reporte_imagenes.id`. Lanza [PhotoUrlException].
  Future<SignedPhotoUrl> sign(int photoId);
}
