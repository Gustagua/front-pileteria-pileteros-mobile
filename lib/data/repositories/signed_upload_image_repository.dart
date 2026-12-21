import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/core/result.dart';
import '../../domain/repositories/image_upload_repository.dart';
import '../../infra/edge_functions/edge_functions_service.dart';
import '../../infra/logging/logger_port.dart';

/// Repositorio de upload provider-agnóstico basado en descriptores firmados.
///
/// El backend decide el provider y puede devolver múltiples intentos.
class SignedUploadImageRepository implements ImageUploadRepository {
  SignedUploadImageRepository({
    EdgeFunctionsService? edgeFunctions,
    http.Client? httpClient,
    LoggerPort? logger,
  })  : _edgeFunctions = edgeFunctions ?? EdgeFunctionsService(),
        _httpClient = httpClient ?? http.Client(),
        _logger = logger;

  final EdgeFunctionsService _edgeFunctions;
  final http.Client _httpClient;
  final LoggerPort? _logger;

  static const _maxImageSizeBytes = 80 * 1024 * 1024; // 80MB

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
      final fileName = '${reportId}_${index ?? timestamp}$ext';

      final descriptors = await _edgeFunctions.signUpload(
        fileNames: [fileName],
        reportId: reportId,
        contentType: mimeType,
      );

      if (descriptors.isEmpty) {
        return const Result.failure(ImageUploadFailure(
          message: 'No se obtuvo descriptor de upload',
        ));
      }

      final descriptor = descriptors.first;
      final bytes = await file.readAsBytes();
      final uploadResult = await _uploadWithAttempts(
        descriptor: descriptor,
        bytes: bytes,
        mimeType: mimeType,
        localPath: localPath,
      );

      if (uploadResult != null) {
        _logger?.info('Imagen subida', ctx: {
          'event': 'upload_success',
          'provider': uploadResult.provider,
          'public_url': uploadResult.publicUrl,
          'size': fileSize,
        });

        return Result.success(ImageUploadResult(
          localPath: localPath,
          remoteUrl: uploadResult.publicUrl,
          size: fileSize,
          mimeType: mimeType,
        ));
      }

      return Result.failure(SignedUploadFailure(
        message: 'Ningún intento de upload fue exitoso',
        localPath: localPath,
      ));
    } on EdgeFunctionException catch (e) {
      _logger?.error('Error Edge Function', ctx: {
        'event': 'upload_edge_error',
        'error': e.message,
      });
      return Result.failure(ImageUploadFailure(
        message: 'Error obteniendo descriptor de upload: ${e.message}',
        localPath: localPath,
      ));
    } on SignedUploadFailure catch (e) {
      return Result.failure(e);
    } on FunctionException {
      rethrow;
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

    return Result.failure(ImageUploadFailure(
      message: 'Error subiendo imágenes: ${errors.join(', ')}',
    ));
  }

  @override
  Future<Result<bool, Failure>> imageExists(String remoteUrl) async {
    try {
      final response = await _httpClient.head(Uri.parse(remoteUrl));
      return Result.success(response.statusCode == 200);
    } catch (e) {
      // Sin red o URL inválida: la imagen se considera ausente (se vuelve a subir).
      _logger?.warn('imageExists falló', ctx: {'error': e.toString()});
      return const Result.success(false);
    }
  }

  @override
  Future<Result<void, Failure>> deleteImage(String remoteUrl) async {
    _logger?.warn('deleteImage no implementado para signed upload', ctx: {
      'event': 'delete_not_implemented',
      'url': remoteUrl,
    });
    return const Result.success(null);
  }

  Future<_UploadAttemptResult?> _uploadWithAttempts({
    required SignedUploadDescriptor descriptor,
    required List<int> bytes,
    required String mimeType,
    required String localPath,
  }) async {
    SignedUploadFailure? lastFailure;

    for (final attempt in descriptor.attempts) {
      final headers = _buildHeaders(attempt.headers, mimeType);

      try {
        final response = await _sendRequest(
          method: attempt.method,
          url: attempt.uploadUrl,
          headers: headers,
          body: bytes,
        );

        if (response.statusCode >= 200 && response.statusCode < 300) {
          return _UploadAttemptResult(
            provider: attempt.provider,
            publicUrl: attempt.publicUrl,
          );
        }

        lastFailure = SignedUploadFailure(
          message: 'Error upload ${attempt.provider}: ${response.statusCode}',
          localPath: localPath,
          statusCode: response.statusCode,
          provider: attempt.provider,
        );
      } catch (e) {
        lastFailure = SignedUploadFailure(
          message: 'Error de red ${attempt.provider}: $e',
          localPath: localPath,
          provider: attempt.provider,
        );
      }

      _logger?.warn('Intento de upload fallido', ctx: {
        'event': 'upload_attempt_failed',
        'provider': attempt.provider,
        'file_path': localPath,
        if (lastFailure.statusCode != null) 'status_code': lastFailure.statusCode,
      });
    }

    if (lastFailure != null) {
      throw lastFailure;
    }

    return null;
  }

  Future<http.Response> _sendRequest({
    required String method,
    required String url,
    required Map<String, String> headers,
    required List<int> body,
  }) {
    final uri = Uri.parse(url);
    return switch (method.toUpperCase()) {
      'PUT' => _httpClient.put(uri, headers: headers, body: body),
      'POST' => _httpClient.post(uri, headers: headers, body: body),
      _ => Future.value(http.Response('Unsupported method: $method', 400)),
    };
  }

  Map<String, String> _buildHeaders(
    Map<String, String> signedHeaders,
    String mimeType,
  ) {
    final headers = <String, String>{
      'Content-Type': mimeType,
    };

    for (final entry in signedHeaders.entries) {
      final key = entry.key.toLowerCase();
      if (key == 'content-type') {
        continue;
      }
      headers[entry.key] = entry.value;
    }

    return headers;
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

class _UploadAttemptResult {
  const _UploadAttemptResult({
    required this.provider,
    required this.publicUrl,
  });

  final String provider;
  final String publicUrl;
}
