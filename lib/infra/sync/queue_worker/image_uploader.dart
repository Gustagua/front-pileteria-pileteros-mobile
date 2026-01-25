// lib/infra/sync/queue_worker/image_uploader.dart
//
// Módulo de subida de imágenes con clasificación de errores.

import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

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

/// Sube imágenes a Supabase Storage con clasificación de errores.
class ImageUploader {
  ImageUploader({required this.supabase});

  final SupabaseClient supabase;

  /// Bucket de Storage para reportes.
  static const _bucket = 'reportes';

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

  /// Sube una imagen individual.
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
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final ext = localPath.split('.').last.toLowerCase();
      final remotePath = 'reportes/$reportLocalId/${timestamp}_$index.$ext';

      await supabase.storage.from(_bucket).upload(remotePath, file);
      final url = supabase.storage.from(_bucket).getPublicUrl(remotePath);

      return _SingleSuccess(url: url);
    } on SocketException catch (e) {
      // Sin conexión: transitorio
      return _SingleTransient(reason: 'Sin conexión: $e');
    } on TimeoutException catch (e) {
      // Timeout: transitorio
      return _SingleTransient(reason: 'Timeout: $e');
    } on StorageException catch (e) {
      // Clasificar errores de Storage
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

  /// Clasifica errores de Supabase Storage.
  _SingleResult _classifyStorageError(StorageException e, String localPath) {
    final statusCodeStr = e.statusCode;
    final statusCode = statusCodeStr != null ? int.tryParse(statusCodeStr) : null;
    final message = e.message.toLowerCase();

    // Errores de servidor (5xx): transitorios
    if (statusCode != null && statusCode >= 500) {
      return _SingleTransient(reason: 'Error servidor Storage: $e');
    }

    // Service Unavailable, Bad Gateway, Gateway Timeout: transitorios
    if (statusCode == 502 || statusCode == 503 || statusCode == 504) {
      return _SingleTransient(reason: 'Storage no disponible: $e');
    }

    // Rate limit: transitorio
    if (statusCode == 429) {
      return _SingleTransient(reason: 'Rate limit Storage: $e');
    }

    // Errores de red en el mensaje: transitorios
    if (message.contains('network') ||
        message.contains('connection') ||
        message.contains('timeout') ||
        message.contains('unavailable')) {
      return _SingleTransient(reason: 'Error de red Storage: $e');
    }

    // Bucket no existe, permisos, etc: definitivos
    if (statusCode == 400 || statusCode == 401 || statusCode == 403) {
      return _SinglePermanent(
          reason: 'Error permisos/config Storage ($statusCode): $e');
    }

    // Payload too large: definitivo
    if (statusCode == 413) {
      return _SinglePermanent(reason: 'Imagen muy grande: $localPath');
    }

    // Unsupported media type: definitivo
    if (statusCode == 415) {
      return _SinglePermanent(reason: 'Formato no soportado: $localPath');
    }

    // 404 en upload: probablemente bucket mal configurado, definitivo
    if (statusCode == 404) {
      return _SinglePermanent(reason: 'Bucket no encontrado: $e');
    }

    // Otros 4xx: definitivos
    if (statusCode != null && statusCode >= 400 && statusCode < 500) {
      return _SinglePermanent(reason: 'Error cliente Storage ($statusCode): $e');
    }

    // Default: transitorio (preferimos reintentar)
    return _SingleTransient(reason: 'Error Storage no clasificado: $e');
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
