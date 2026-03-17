import '../core/result.dart';

/// Resultado de subir una imagen.
class ImageUploadResult {
  const ImageUploadResult({
    required this.localPath,
    required this.remoteUrl,
    required this.size,
    this.mimeType,
  });

  /// Path local de la imagen original.
  final String localPath;

  /// URL remota donde se subió (Cloudflare R2).
  final String remoteUrl;

  /// Tamaño en bytes.
  final int size;

  /// Tipo MIME detectado.
  final String? mimeType;
}

/// Interfaz para upload de imágenes a Cloudflare R2.
///
/// Esta abstracción permite:
/// - Testing con implementación mock
/// - Cambio de backend de storage sin afectar el resto del código
/// - Manejo centralizado de errores de upload
abstract interface class ImageUploadRepository {
  // ══════════════════════════════════════════════════════════════════════════
  // UPLOAD
  // ══════════════════════════════════════════════════════════════════════════

  /// Sube una imagen a Cloudflare R2.
  ///
  /// [localPath] - Ruta local de la imagen.
  /// [reportId] - ID del reporte asociado (para organizar en buckets).
  /// [index] - Índice de la imagen en el reporte (para naming).
  ///
  /// Retorna la URL pública de la imagen subida.
  Future<Result<ImageUploadResult, Failure>> uploadImage({
    required String localPath,
    required String reportId,
    int? index,
  });

  /// Sube múltiples imágenes en batch.
  ///
  /// Retorna una lista con el resultado de cada upload.
  /// Si alguna falla, las demás continúan.
  Future<Result<List<ImageUploadResult>, Failure>> uploadImages({
    required List<String> localPaths,
    required String reportId,
  });

  // ══════════════════════════════════════════════════════════════════════════
  // VALIDACIÓN
  // ══════════════════════════════════════════════════════════════════════════

  /// Verifica si una imagen existe en R2.
  Future<Result<bool, Failure>> imageExists(String remoteUrl);

  /// Elimina una imagen de R2.
  Future<Result<void, Failure>> deleteImage(String remoteUrl);

  // ══════════════════════════════════════════════════════════════════════════
  // CONFIGURACIÓN
  // ══════════════════════════════════════════════════════════════════════════

  /// Tamaño máximo permitido para imágenes (en bytes).
  int get maxImageSizeBytes;

  /// Formatos de imagen permitidos.
  List<String> get allowedMimeTypes;
}

/// Errores específicos de upload de imágenes.
class ImageUploadFailure extends Failure {
  const ImageUploadFailure({required super.message, this.localPath});

  final String? localPath;
}

class ImageTooLargeFailure extends ImageUploadFailure {
  const ImageTooLargeFailure({
    required super.message,
    super.localPath,
    required this.actualSize,
    required this.maxSize,
  });

  final int actualSize;
  final int maxSize;
}

class ImageFormatNotAllowedFailure extends ImageUploadFailure {
  const ImageFormatNotAllowedFailure({
    required super.message,
    super.localPath,
    required this.mimeType,
  });

  final String mimeType;
}

class SignedUploadFailure extends ImageUploadFailure {
  const SignedUploadFailure({
    required super.message,
    super.localPath,
    this.statusCode,
    this.provider,
    this.providerErrorCode,
  });

  final int? statusCode;
  final String? provider;
  final String? providerErrorCode;
}

class R2UploadFailure extends SignedUploadFailure {
  const R2UploadFailure({
    required super.message,
    super.localPath,
    super.statusCode,
    String? r2ErrorCode,
  }) : super(provider: 'r2', providerErrorCode: r2ErrorCode);
}
