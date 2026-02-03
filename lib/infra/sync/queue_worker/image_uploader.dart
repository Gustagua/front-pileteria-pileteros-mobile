// lib/infra/sync/queue_worker/image_uploader.dart
//
// Módulo de subida de imágenes a Cloudflare R2 con clasificación de errores.

import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../infra/edge_functions/edge_functions_service.dart';

/// Resultado de subida de imágenes.
sealed class ImageUploadResult {
  const ImageUploadResult();
}

/// Todas las imágenes subidas exitosamente.
class ImageUploadSuccess extends ImageUploadResult {
  const ImageUploadSuccess({required this.urls});
  final List<String> urls;
}

/// Error transitorio (conexión, timeout, servidor caído).
/// El item completo debe reintentarse.
class ImageUploadTransientError extends ImageUploadResult {
  const ImageUploadTransientError({
    required this.reason,
    required this.failedPath,
  });
  final String reason;
  final String failedPath;
}

/// Algunas imágenes tuvieron errores definitivos.
/// El reporte puede subirse, pero hay que notificar las imágenes perdidas.
class ImageUploadPartialSuccess extends ImageUploadResult {
  const ImageUploadPartialSuccess({
    required this.urls,
    required this.skippedImages,
  });
  final List<String> urls;
  final List<SkippedImage> skippedImages;
}

/// Imagen omitida por error definitivo.
class SkippedImage {
  const SkippedImage({
    required this.localPath,
    required this.reason,
  });
  final String localPath;
  final String reason;
}

/// Sube imágenes a Cloudflare R2 con clasificación de errores.
///
/// Flujo:
/// 1. Solicita URLs firmadas a Edge Function sign-upload
/// 2. Sube cada archivo directamente a R2 con PUT
/// 3. Clasifica errores como transitorios o definitivos
class ImageUploader {
  ImageUploader({
    required this.supabase,
    EdgeFunctionsService? edgeFunctions,
    http.Client? httpClient,
  })  : _edgeFunctions = edgeFunctions ?? EdgeFunctionsService(),
        _httpClient = httpClient ?? http.Client();

  final SupabaseClient supabase;
  final EdgeFunctionsService _edgeFunctions;
  final http.Client _httpClient;

  /// Bucket de Storage para reportes (local).
  static const _bucket = 'reportes';

  bool get _useR2 => EnvironmentConfig.current != GustaguaEnvironment.local;

  /// Sube todas las imágenes del payload.
  ///
  /// Retorna:
  /// - [ImageUploadSuccess] si todas se subieron OK
  /// - [ImageUploadTransientError] si hay error de conexión (reintentar todo)
  /// - [ImageUploadPartialSuccess] si algunas fallaron definitivamente
  Future<ImageUploadResult> uploadAll({
    required List<String> localPaths,
    required String reportLocalId,
  }) async {
    final urls = <String>[];
    final skipped = <SkippedImage>[];

    for (var i = 0; i < localPaths.length; i++) {
      final localPath = localPaths[i];

      final result = await _uploadSingle(
        localPath: localPath,
        reportLocalId: reportLocalId,
        index: i,
      );

      switch (result) {
        case _SingleSuccess(:final url):
          urls.add(url);
        case _SingleTransient(:final reason):
          // Error transitorio: abortar y reintentar todo
          return ImageUploadTransientError(
            reason: reason,
            failedPath: localPath,
          );
        case _SinglePermanent(:final reason):
          // Error definitivo: marcar y continuar
          skipped.add(SkippedImage(localPath: localPath, reason: reason));
      }
    }

    if (skipped.isEmpty) {
      return ImageUploadSuccess(urls: urls);
    } else {
      return ImageUploadPartialSuccess(urls: urls, skippedImages: skipped);
    }
  }

  /// Sube una imagen individual usando R2 con URL firmada.
  Future<_SingleResult> _uploadSingle({
    required String localPath,
    required String reportLocalId,
    required int index,
  }) async {
    final file = File(localPath);

    // Archivo no existe: error definitivo
    if (!file.existsSync()) {
      return _SinglePermanent(reason: 'Archivo no existe: $localPath');
    }

    // Archivo vacío: error definitivo
    final fileSize = await file.length();
    if (fileSize == 0) {
      return _SinglePermanent(reason: 'Archivo vacío: $localPath');
    }

    try {
      if (!_useR2) {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final ext = path.extension(localPath).toLowerCase();
        final remotePath = 'reportes/$reportLocalId/${timestamp}_$index$ext';

        await supabase.storage.from(_bucket).upload(remotePath, file);
        final url = supabase.storage.from(_bucket).getPublicUrl(remotePath);

        return _SingleSuccess(url: url);
      }

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final ext = path.extension(localPath).toLowerCase();
      final fileName = '${reportLocalId}_${index}_$timestamp$ext';
      final mimeType = _getMimeType(ext) ?? 'image/jpeg';

      final signedUrls = await _edgeFunctions.signUpload(
        fileNames: [fileName],
        reportId: reportLocalId,
        contentType: mimeType,
      );

      if (signedUrls.isEmpty) {
        return _SingleTransient(reason: 'No se obtuvo URL firmada');
      }

      final signed = signedUrls.first;

      final bytes = await file.readAsBytes();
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

      final response = await _httpClient.put(
        Uri.parse(signed.uploadUrl),
        headers: headers,
        body: bytes,
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return _SingleSuccess(url: signed.publicUrl);
      }

      return _classifyR2Error(response.statusCode, response.body, localPath);
    } on SocketException catch (e) {
      // Sin conexión: transitorio
      return _SingleTransient(reason: 'Sin conexión: $e');
    } on TimeoutException catch (e) {
      // Timeout: transitorio
      return _SingleTransient(reason: 'Timeout: $e');
    } on FunctionException catch (e) {
      // Error de Edge Function
      return _classifyEdgeFunctionError(e, localPath);
    } on EdgeFunctionException catch (e) {
      // Error de nuestro wrapper
      return _SingleTransient(reason: 'Error Edge Function: ${e.message}');
    } on StorageException catch (e) {
      return _classifyStorageError(e, localPath);
    } on HttpException catch (e) {
      // HTTP errors genéricos
      return _classifyHttpError(e);
    } catch (e) {
      // Error desconocido: tratar como transitorio por seguridad
      // (preferimos reintentar a perder imágenes)
      return _SingleTransient(reason: 'Error desconocido: $e');
    }
  }

  /// Obtiene el MIME type por extensión.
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

  /// Clasifica errores de R2 (PUT directo).
  _SingleResult _classifyR2Error(int statusCode, String body, String localPath) {
    // Errores de servidor (5xx): transitorios
    if (statusCode >= 500) {
      return _SingleTransient(reason: 'Error servidor R2 ($statusCode)');
    }

    // Service Unavailable, Bad Gateway, Gateway Timeout: transitorios
    if (statusCode == 502 || statusCode == 503 || statusCode == 504) {
      return _SingleTransient(reason: 'R2 no disponible ($statusCode)');
    }

    // Rate limit: transitorio
    if (statusCode == 429) {
      return _SingleTransient(reason: 'Rate limit R2');
    }

    // Payload too large: definitivo
    if (statusCode == 413) {
      return _SinglePermanent(reason: 'Imagen muy grande: $localPath');
    }

    // Unsupported media type: definitivo
    if (statusCode == 415) {
      return _SinglePermanent(reason: 'Formato no soportado: $localPath');
    }

    // Firma expirada o inválida: transitorio (pedir nueva firma)
    if (statusCode == 403) {
      final lowerBody = body.toLowerCase();
      if (lowerBody.contains('expired') || lowerBody.contains('signature')) {
        return _SingleTransient(reason: 'Firma R2 expirada, reintentar');
      }
      return _SinglePermanent(reason: 'Acceso denegado R2: $localPath');
    }

    // Otros 4xx: definitivos
    if (statusCode >= 400 && statusCode < 500) {
      return _SinglePermanent(reason: 'Error cliente R2 ($statusCode): $localPath');
    }

    // Default: transitorio
    return _SingleTransient(reason: 'Error R2 no clasificado ($statusCode)');
  }

  /// Clasifica errores de Supabase Storage (local).
  _SingleResult _classifyStorageError(StorageException e, String localPath) {
    final statusCodeStr = e.statusCode;
    final statusCode = statusCodeStr != null ? int.tryParse(statusCodeStr) : null;
    final message = e.message.toLowerCase();

    if (statusCode != null && statusCode >= 500) {
      return _SingleTransient(reason: 'Error servidor Storage: $e');
    }

    if (statusCode == 502 || statusCode == 503 || statusCode == 504) {
      return _SingleTransient(reason: 'Storage no disponible: $e');
    }

    if (statusCode == 429) {
      return _SingleTransient(reason: 'Rate limit Storage: $e');
    }

    if (message.contains('network') ||
        message.contains('connection') ||
        message.contains('timeout') ||
        message.contains('unavailable')) {
      return _SingleTransient(reason: 'Error de red Storage: $e');
    }

    if (statusCode == 400 || statusCode == 401 || statusCode == 403) {
      return _SinglePermanent(
          reason: 'Error permisos/config Storage ($statusCode): $e');
    }

    if (statusCode == 413) {
      return _SinglePermanent(reason: 'Imagen muy grande: $localPath');
    }

    if (statusCode == 415) {
      return _SinglePermanent(reason: 'Formato no soportado: $localPath');
    }

    if (statusCode == 404) {
      return _SinglePermanent(reason: 'Bucket no encontrado: $e');
    }

    if (statusCode != null && statusCode >= 400 && statusCode < 500) {
      return _SinglePermanent(reason: 'Error cliente Storage ($statusCode): $e');
    }

    return _SingleTransient(reason: 'Error Storage no clasificado: $e');
  }

  /// Clasifica errores de Edge Function (sign-upload).
  _SingleResult _classifyEdgeFunctionError(FunctionException e, String localPath) {
    final status = e.status;

    // Errores de servidor: transitorios
    if (status >= 500) {
      return _SingleTransient(reason: 'Error servidor Edge Function ($status)');
    }

    // Rate limit: transitorio
    if (status == 429) {
      return _SingleTransient(reason: 'Rate limit sign-upload');
    }

    // Auth error: transitorio (podría ser token expirado)
    if (status == 401) {
      return _SingleTransient(reason: 'Auth expirado sign-upload');
    }

    // Otros errores: transitorios por defecto
    return _SingleTransient(reason: 'Error sign-upload ($status): ${e.details}');
  }

  /// Clasifica errores HTTP genéricos.
  _SingleResult _classifyHttpError(HttpException e) {
    final message = e.message.toLowerCase();

    if (message.contains('connection') ||
        message.contains('timeout') ||
        message.contains('reset')) {
      return _SingleTransient(reason: 'Error HTTP conexión: $e');
    }

    // Default: transitorio
    return _SingleTransient(reason: 'Error HTTP: $e');
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// INTERNAL RESULT TYPES
// ══════════════════════════════════════════════════════════════════════════════

sealed class _SingleResult {}

class _SingleSuccess extends _SingleResult {
  _SingleSuccess({required this.url});
  final String url;
}

class _SingleTransient extends _SingleResult {
  _SingleTransient({required this.reason});
  final String reason;
}

class _SinglePermanent extends _SingleResult {
  _SinglePermanent({required this.reason});
  final String reason;
}
