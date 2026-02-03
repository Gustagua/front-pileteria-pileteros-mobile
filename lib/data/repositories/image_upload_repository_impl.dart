import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/core/result.dart';
import '../../domain/repositories/image_upload_repository.dart';
import '../../infra/edge_functions/edge_functions_service.dart';
import '../../infra/logging/logger_port.dart';

/// Implementación de ImageUploadRepository usando Cloudflare R2.
///
/// Flujo:
/// 1. Solicita URL firmada a Edge Function sign-upload
/// 2. Sube el archivo directamente a R2 con PUT
/// 3. Retorna la URL pública
///
/// Las credenciales de R2 NUNCA salen del servidor.
class ImageUploadRepositoryImpl implements ImageUploadRepository {
  ImageUploadRepositoryImpl({
    EdgeFunctionsService? edgeFunctionsService,
    http.Client? httpClient,
    LoggerPort? logger,
    SupabaseClient? supabaseClient,
    String? bucketName,
  })  : _edgeFunctions = edgeFunctionsService ?? EdgeFunctionsService(),
        _httpClient = httpClient ?? http.Client(),
        _logger = logger,
        _supabase = supabaseClient,
        _bucketName = bucketName ?? 'reportes';

  final EdgeFunctionsService _edgeFunctions;
  final http.Client _httpClient;
  final LoggerPort? _logger;
  SupabaseClient? _supabase;
  final String _bucketName;

  bool get _useR2 => EnvironmentConfig.current != GustaguaEnvironment.local;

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

      // ─────────────────────────────────────────────────────────────────────
      // 1. Validaciones locales
      // ─────────────────────────────────────────────────────────────────────
      if (!file.existsSync()) {
        return Result.failure(ImageUploadFailure(
          message: 'Archivo no encontrado: $localPath',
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

      if (!_useR2) {
        // ───────────────────────────────────────────────────────────────────
        // LOCAL: usar Supabase Storage
        // ───────────────────────────────────────────────────────────────────
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final filename = '${reportId}_${index ?? timestamp}$ext';
        final remotePath = 'reportes/$reportId/$filename';

        await _client.storage.from(_bucketName).upload(
          remotePath,
          file,
          fileOptions: FileOptions(
            cacheControl: '3600',
            contentType: mimeType,
            upsert: true,
          ),
        );

        final remoteUrl = _client.storage
            .from(_bucketName)
            .getPublicUrl(remotePath);

        return Result.success(ImageUploadResult(
          localPath: localPath,
          remoteUrl: remoteUrl,
          size: fileSize,
          mimeType: mimeType,
        ));
      }

      // ─────────────────────────────────────────────────────────────────────
      // PROD/DEBUG: usar R2 con URL firmada
      // ─────────────────────────────────────────────────────────────────────
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = '${reportId}_${index ?? timestamp}$ext';

      _logger?.debug('Solicitando URL firmada', ctx: {
        'event': 'upload_request_sign',
        'file': fileName,
        'size': fileSize,
      });

      final signedUrls = await _edgeFunctions.signUpload(
        fileNames: [fileName],
        reportId: reportId,
        contentType: mimeType,
      );

      if (signedUrls.isEmpty) {
        return const Result.failure(ImageUploadFailure(
          message: 'No se obtuvo URL firmada',
        ));
      }

      final signed = signedUrls.first;

      final bytes = await file.readAsBytes();

      final headers = <String, String>{
        'Content-Type': mimeType,
      };

      for (final entry in signed.headers.entries) {
        final key = entry.key.toLowerCase();
        if (key == 'authorization' ||
            key == 'x-amz-date' ||
            key == 'x-amz-content-sha256') {
          if (key == 'authorization') {
            headers['Authorization'] = entry.value;
          } else {
            headers[entry.key] = entry.value;
          }
        }
      }

      _logger?.debug('Subiendo a R2', ctx: {
        'event': 'upload_put_start',
        'url': signed.uploadUrl,
        'size': bytes.length,
      });

      final response = await _httpClient.put(
        Uri.parse(signed.uploadUrl),
        headers: headers,
        body: bytes,
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        _logger?.error('Error PUT R2', ctx: {
          'event': 'upload_put_error',
          'status': response.statusCode,
          'body': response.body.length > 200
              ? response.body.substring(0, 200)
              : response.body,
        });
        return Result.failure(ImageUploadFailure(
          message: 'Error subiendo a R2: ${response.statusCode}',
          localPath: localPath,
        ));
      }

      _logger?.info('Imagen subida exitosamente', ctx: {
        'event': 'upload_success',
        'public_url': signed.publicUrl,
        'size': fileSize,
      });

      return Result.success(ImageUploadResult(
        localPath: localPath,
        remoteUrl: signed.publicUrl,
        size: fileSize,
        mimeType: mimeType,
      ));
    } on EdgeFunctionException catch (e) {
      _logger?.error('Error Edge Function', ctx: {
        'event': 'upload_edge_error',
        'error': e.message,
      });
      return Result.failure(ImageUploadFailure(
        message: 'Error obteniendo URL firmada: ${e.message}',
        localPath: localPath,
      ));
    } on StorageException catch (e) {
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

    if (!_useR2) {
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

    final results = <ImageUploadResult>[];
    final errors = <String>[];

    // ─────────────────────────────────────────────────────────────────────────
    // Validar y preparar archivos
    // ─────────────────────────────────────────────────────────────────────────
    final validFiles = <MapEntry<String, String>>[]; // path -> fileName

    for (var i = 0; i < localPaths.length; i++) {
      final localPath = localPaths[i];
      final file = File(localPath);

      if (!file.existsSync()) {
        errors.add('$localPath: Archivo no existe');
        continue;
      }

      final fileSize = await file.length();
      if (fileSize > _maxImageSizeBytes) {
        errors.add('$localPath: Demasiado grande (${fileSize ~/ 1024}KB)');
        continue;
      }

      final ext = path.extension(localPath).toLowerCase();
      final mimeType = _getMimeType(ext);
      if (mimeType == null || !_allowedMimeTypes.contains(mimeType)) {
        errors.add('$localPath: Formato no permitido');
        continue;
      }

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = '${reportId}_${i}_$timestamp$ext';
      validFiles.add(MapEntry(localPath, fileName));
    }

    if (validFiles.isEmpty) {
      return Result.failure(ImageUploadFailure(
        message: 'Ningún archivo válido: ${errors.join(', ')}',
      ));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Solicitar URLs firmadas en batch
    // ─────────────────────────────────────────────────────────────────────────
    try {
      final signedUrls = await _edgeFunctions.signUpload(
        fileNames: validFiles.map((e) => e.value).toList(),
        reportId: reportId,
      );

      if (signedUrls.length != validFiles.length) {
        _logger?.warn('Mismatch en URLs firmadas', ctx: {
          'event': 'upload_sign_mismatch',
          'expected': validFiles.length,
          'received': signedUrls.length,
        });
      }

      // ───────────────────────────────────────────────────────────────────────
      // Subir cada archivo
      // ───────────────────────────────────────────────────────────────────────
      for (var i = 0; i < signedUrls.length && i < validFiles.length; i++) {
        final localPath = validFiles[i].key;
        final signed = signedUrls[i];

        final file = File(localPath);
        final bytes = await file.readAsBytes();
        final ext = path.extension(localPath).toLowerCase();
        final mimeType = _getMimeType(ext) ?? 'image/jpeg';

        final headers = <String, String>{
          'Content-Type': mimeType,
        };
        for (final entry in signed.headers.entries) {
          final key = entry.key.toLowerCase();
          if (key == 'authorization') {
            headers['Authorization'] = entry.value;
          } else if (key == 'x-amz-date' || key == 'x-amz-content-sha256') {
            headers[entry.key] = entry.value;
          }
        }

        try {
          final response = await _httpClient.put(
            Uri.parse(signed.uploadUrl),
            headers: headers,
            body: bytes,
          );

          if (response.statusCode >= 200 && response.statusCode < 300) {
            results.add(ImageUploadResult(
              localPath: localPath,
              remoteUrl: signed.publicUrl,
              size: bytes.length,
              mimeType: mimeType,
            ));
          } else {
            errors.add('$localPath: PUT error ${response.statusCode}');
          }
        } catch (e) {
          errors.add('$localPath: $e');
        }
      }

      if (results.isNotEmpty) {
        return Result.success(results);
      }

      return Result.failure(ImageUploadFailure(
        message: 'Error subiendo imágenes: ${errors.join(', ')}',
      ));
    } catch (e) {
      return Result.failure(ImageUploadFailure(
        message: 'Error obteniendo URLs firmadas: $e',
      ));
    }
  }

  @override
  Future<Result<bool, Failure>> imageExists(String remoteUrl) async {
    if (!_useR2) {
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

    try {
      final response = await _httpClient.head(Uri.parse(remoteUrl));
      return Result.success(response.statusCode == 200);
    } catch (e) {
      return const Result.success(false);
    }
  }

  @override
  Future<Result<void, Failure>> deleteImage(String remoteUrl) async {
    if (!_useR2) {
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

    _logger?.warn('deleteImage no implementado para R2', ctx: {
      'event': 'delete_not_implemented',
      'url': remoteUrl,
    });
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
