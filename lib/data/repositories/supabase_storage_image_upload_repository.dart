// lib/data/repositories/supabase_storage_image_upload_repository.dart
//
// Implementación de ImageUploadRepository para Supabase Storage local.
// Se usa solo en desarrollo local (EnvironmentConfig.local).

import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/core/result.dart';
import '../../domain/repositories/image_upload_repository.dart';
import '../../infra/logging/logger_port.dart';

/// Implementación de [ImageUploadRepository] para Supabase Storage local.
///
/// Sube imágenes directamente al bucket 'reportes' de Supabase Storage.
/// Esta implementación se usa solo en desarrollo local.
class SupabaseStorageImageUploadRepository implements ImageUploadRepository {
  SupabaseStorageImageUploadRepository({
    required SupabaseClient client,
    LoggerPort? logger,
  })  : _client = client,
        _logger = logger;

  final SupabaseClient _client;
  final LoggerPort? _logger;

  static const _bucketName = 'reportes';
  static const _maxImageSizeBytes = 10 * 1024 * 1024; // 10MB

  static const _allowedMimeTypes = [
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
      if (!file.existsSync()) {
        return Result.failure(ImageUploadFailure(
          message: 'Archivo no encontrado',
          localPath: localPath,
        ));
      }

      final fileSize = await file.length();
      if (fileSize > _maxImageSizeBytes) {
        return Result.failure(ImageTooLargeFailure(
          message: 'Imagen demasiado grande',
          localPath: localPath,
          actualSize: fileSize,
          maxSize: _maxImageSizeBytes,
        ));
      }

      final ext = path.extension(localPath).toLowerCase();
      final mimeType = _getMimeType(ext);
      if (mimeType == null || !_allowedMimeTypes.contains(mimeType)) {
        return Result.failure(ImageFormatNotAllowedFailure(
          message: 'Formato de imagen no permitido: $ext',
          localPath: localPath,
          mimeType: mimeType ?? 'unknown',
        ));
      }

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final filename = '${reportId}_${index ?? timestamp}$ext';
      final remotePath = 'reportes/$reportId/$filename';

      _logger?.debug('Subiendo a Supabase Storage', ctx: {
        'event': 'upload_storage_start',
        'path': remotePath,
        'size': fileSize,
      });

      await _client.storage.from(_bucketName).upload(
        remotePath,
        file,
        fileOptions: FileOptions(
          cacheControl: '3600',
          contentType: mimeType,
          upsert: true,
        ),
      );

      final remoteUrl = _client.storage.from(_bucketName).getPublicUrl(remotePath);

      _logger?.info('Imagen subida a Storage', ctx: {
        'event': 'upload_storage_success',
        'url': remoteUrl,
        'size': fileSize,
      });

      return Result.success(ImageUploadResult(
        localPath: localPath,
        remoteUrl: remoteUrl,
        size: fileSize,
        mimeType: mimeType,
      ));
    } on StorageException catch (e) {
      _logger?.error('Error Storage', ctx: {
        'event': 'upload_storage_error',
        'error': e.message,
        'statusCode': e.statusCode,
      });
      return Result.failure(ImageUploadFailure(
        message: 'Error de Storage: ${e.message}',
        localPath: localPath,
      ));
    } catch (e, st) {
      _logger?.error('Error subiendo imagen', ctx: {
        'event': 'upload_exception',
        'error': e.toString(),
        'stacktrace': st.toString().split('\n').take(5).join('\n'),
      });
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
    if (localPaths.isEmpty) {
      return const Result.success([]);
    }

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

    if (results.isNotEmpty) {
      return Result.success(results);
    }

    if (errors.isNotEmpty) {
      return Result.failure(ImageUploadFailure(
        message: 'Error subiendo imágenes: ${errors.join(', ')}',
      ));
    }

    return const Result.success([]);
  }

  @override
  Future<Result<bool, Failure>> imageExists(String remoteUrl) async {
    try {
      final uri = Uri.parse(remoteUrl);
      final pathSegments = uri.pathSegments;

      if (pathSegments.length < 2) {
        return const Result.success(false);
      }

      final bucketIndex = pathSegments.indexOf(_bucketName);
      if (bucketIndex == -1 || bucketIndex >= pathSegments.length - 1) {
        return const Result.success(false);
      }

      final storagePath = pathSegments.sublist(bucketIndex + 1).join('/');

      final files = await _client.storage
          .from(_bucketName)
          .list(path: path.dirname(storagePath));

      final fileName = path.basename(storagePath);
      final exists = files.any((f) => f.name == fileName);

      return Result.success(exists);
    } catch (e) {
      return const Result.success(false);
    }
  }

  @override
  Future<Result<void, Failure>> deleteImage(String remoteUrl) async {
    try {
      final uri = Uri.parse(remoteUrl);
      final pathSegments = uri.pathSegments;

      final bucketIndex = pathSegments.indexOf(_bucketName);
      if (bucketIndex == -1 || bucketIndex >= pathSegments.length - 1) {
        return const Result.failure(
          ImageUploadFailure(message: 'Invalid storage URL'),
        );
      }

      final storagePath = pathSegments.sublist(bucketIndex + 1).join('/');

      await _client.storage.from(_bucketName).remove([storagePath]);

      _logger?.info('Imagen eliminada de Storage', ctx: {
        'event': 'delete_storage_success',
        'url': remoteUrl,
      });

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
