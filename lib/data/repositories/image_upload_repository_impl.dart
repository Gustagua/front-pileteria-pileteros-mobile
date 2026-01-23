import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/core/result.dart';
import '../../domain/repositories/image_upload_repository.dart';

/// Implementación de ImageUploadRepository usando Supabase Storage.
///
/// Sube imágenes al bucket 'reportes' de Supabase Storage.
/// Las imágenes se organizan por reportId en carpetas.
class ImageUploadRepositoryImpl implements ImageUploadRepository {
  ImageUploadRepositoryImpl({
    SupabaseClient? supabaseClient,
    String? bucketName,
  })  : _supabase = supabaseClient,
        _bucketName = bucketName ?? 'reportes';

  SupabaseClient? _supabase;
  final String _bucketName;

  /// Obtiene el cliente Supabase (lazy initialization).
  SupabaseClient get _client {
    _supabase ??= Supabase.instance.client;
    return _supabase!;
  }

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

      // Generar path remoto único
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final filename = '${reportId}_${index ?? timestamp}$ext';
      final remotePath = 'reportes/$reportId/$filename';

      // Upload a Supabase Storage
      await _client.storage.from(_bucketName).upload(
        remotePath,
        file,
        fileOptions: FileOptions(
          cacheControl: '3600',
          contentType: mimeType,
          upsert: true, // Sobrescribir si existe
        ),
      );

      // Obtener URL pública
      final remoteUrl = _client.storage
          .from(_bucketName)
          .getPublicUrl(remotePath);

      return Result.success(ImageUploadResult(
        localPath: localPath,
        remoteUrl: remoteUrl,
        size: fileSize,
        mimeType: mimeType,
      ));
    } on StorageException catch (e) {
      return Result.failure(ImageUploadFailure(
        message: 'Error de Storage: ${e.message}',
        localPath: localPath,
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
    try {
      // Extraer el path del URL
      final uri = Uri.parse(remoteUrl);
      final pathSegments = uri.pathSegments;
      
      // El path después del bucket name
      if (pathSegments.length < 2) {
        return const Result.success(false);
      }

      // Buscar el índice del bucket en el path
      final bucketIndex = pathSegments.indexOf(_bucketName);
      if (bucketIndex == -1 || bucketIndex >= pathSegments.length - 1) {
        return const Result.success(false);
      }

      final storagePath = pathSegments.sublist(bucketIndex + 1).join('/');
      
      // Intentar obtener info del archivo
      final files = await _client.storage
          .from(_bucketName)
          .list(path: path.dirname(storagePath));

      final fileName = path.basename(storagePath);
      final exists = files.any((f) => f.name == fileName);
      
      return Result.success(exists);
    } catch (e) {
      // Si hay error, asumir que no existe
      return const Result.success(false);
    }
  }

  @override
  Future<Result<void, Failure>> deleteImage(String remoteUrl) async {
    try {
      // Extraer el path del URL
      final uri = Uri.parse(remoteUrl);
      final pathSegments = uri.pathSegments;
      
      // Buscar el índice del bucket en el path
      final bucketIndex = pathSegments.indexOf(_bucketName);
      if (bucketIndex == -1 || bucketIndex >= pathSegments.length - 1) {
        return const Result.failure(
          ImageUploadFailure(message: 'Invalid storage URL'),
        );
      }

      final storagePath = pathSegments.sublist(bucketIndex + 1).join('/');
      
      await _client.storage.from(_bucketName).remove([storagePath]);
      
      return const Result.success(null);
    } on StorageException catch (e) {
      return Result.failure(
        ImageUploadFailure(message: 'Error eliminando imagen: ${e.message}'),
      );
    } catch (e) {
      return Result.failure(
        ImageUploadFailure(message: 'Error eliminando imagen: $e'),
      );
    }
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
