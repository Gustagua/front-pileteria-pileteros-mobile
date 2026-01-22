import 'dart:io';

import 'package:path/path.dart' as path;

import '../../domain/core/result.dart';
import '../../domain/repositories/image_upload_repository.dart';

/// Implementación de ImageUploadRepository para Cloudflare R2.
///
/// TODO: Esta es una implementación placeholder. Implementar conexión
/// real a Cloudflare R2 cuando se configure el bucket.
///
/// Configuración requerida en .env:
/// - R2_ACCOUNT_ID
/// - R2_ACCESS_KEY_ID
/// - R2_SECRET_ACCESS_KEY
/// - R2_BUCKET_NAME
/// - R2_PUBLIC_URL
class ImageUploadRepositoryImpl implements ImageUploadRepository {
  ImageUploadRepositoryImpl({
    String? r2AccountId,
    String? r2AccessKeyId,
    String? r2SecretAccessKey,
    String? r2BucketName,
    String? r2PublicUrl,
  })  : _r2AccountId = r2AccountId,
        _r2AccessKeyId = r2AccessKeyId,
        _r2SecretAccessKey = r2SecretAccessKey,
        _r2BucketName = r2BucketName ?? 'gustagua-reportes',
        _r2PublicUrl = r2PublicUrl ?? 'https://r2.gustagua.com';

  // ignore: unused_field
  final String? _r2AccountId;
  // ignore: unused_field
  final String? _r2AccessKeyId;
  // ignore: unused_field
  final String? _r2SecretAccessKey;
  final String _r2BucketName;
  final String _r2PublicUrl;

  // Configuración
  static const int _maxImageSizeBytes = 10 * 1024 * 1024; // 10MB
  static const List<String> _allowedMimeTypes = [
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/heic',
    'image/heif',
  ];

  @override
  int get maxImageSizeBytes => _maxImageSizeBytes;

  @override
  List<String> get allowedMimeTypes => _allowedMimeTypes;

  @override
  Future<Result<ImageUploadResult, Failure>> uploadImage({
    required String localPath,
    required String reportId,
    int? index,
  }) async {
    try {
      final file = File(localPath);

      // Verificar que el archivo existe
      if (!file.existsSync()) {
        return Result.failure(ImageUploadFailure(
          message: 'Archivo no encontrado: $localPath',
          localPath: localPath,
        ));
      }

      // Verificar tamaño
      final fileSize = await file.length();
      if (fileSize > _maxImageSizeBytes) {
        return Result.failure(ImageTooLargeFailure(
          message: 'Imagen demasiado grande',
          localPath: localPath,
          actualSize: fileSize,
          maxSize: _maxImageSizeBytes,
        ));
      }

      // Detectar MIME type por extensión
      final ext = path.extension(localPath).toLowerCase();
      final mimeType = _getMimeType(ext);
      if (mimeType == null || !_allowedMimeTypes.contains(mimeType)) {
        return Result.failure(ImageFormatNotAllowedFailure(
          message: 'Formato de imagen no permitido: $ext',
          localPath: localPath,
          mimeType: mimeType ?? 'unknown',
        ));
      }

      // TODO: Implementar upload real a R2
      // Por ahora, simular el upload devolviendo una URL placeholder
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final filename = '${reportId}_${index ?? timestamp}$ext';
      final remoteUrl = '$_r2PublicUrl/$_r2BucketName/reportes/$reportId/$filename';

      // En producción, aquí iría:
      // 1. Obtener pre-signed URL de Supabase Edge Function
      // 2. Upload directo a R2 usando la pre-signed URL
      // 3. Retornar la URL pública
      
      // Simular delay de red
      await Future.delayed(const Duration(milliseconds: 100));

      return Result.success(ImageUploadResult(
        localPath: localPath,
        remoteUrl: remoteUrl,
        size: fileSize,
        mimeType: mimeType,
      ));
    } catch (e) {
      return Result.failure(ImageUploadFailure(
        message: 'Error subiendo imagen: $e',
        localPath: localPath,
      ));
    }
  }

  @override
  Future<Result<List<ImageUploadResult>, Failure>> uploadImages({
    required List<String> localPaths,
    required String reportId,
  }) async {
    final results = <ImageUploadResult>[];
    final errors = <String>[];

    for (var i = 0; i < localPaths.length; i++) {
      final result = await uploadImage(
        localPath: localPaths[i],
        reportId: reportId,
        index: i,
      );

      if (result.isSuccess) {
        results.add(result.value);
      } else {
        errors.add('${localPaths[i]}: ${result.error.message}');
      }
    }

    // Retornar éxito si al menos una imagen se subió
    if (results.isNotEmpty) {
      return Result.success(results);
    }

    // Si todas fallaron, retornar error
    if (errors.isNotEmpty) {
      return Result.failure(ImageUploadFailure(
        message: 'Error subiendo imágenes: ${errors.join(', ')}',
      ));
    }

    // No había imágenes que subir
    return const Result.success([]);
  }

  @override
  Future<Result<bool, Failure>> imageExists(String remoteUrl) async {
    // TODO: Implementar verificación HEAD request a R2
    // Por ahora, asumir que existe
    return const Result.success(true);
  }

  @override
  Future<Result<void, Failure>> deleteImage(String remoteUrl) async {
    // TODO: Implementar DELETE a R2
    // Por ahora, simular éxito
    return const Result.success(null);
  }

  String? _getMimeType(String extension) {
    return switch (extension) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.heic' => 'image/heic',
      '.heif' => 'image/heif',
      _ => null,
    };
  }
}
