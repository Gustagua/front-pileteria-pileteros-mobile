// lib/infra/sync/queue_worker/image_uploader.dart
//
// Módulo de subida de imágenes con clasificación de errores para el queue worker.
// Usa ImageUploadRepository inyectado para la subida real.

import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/core/result.dart';
import '../../../domain/repositories/image_upload_repository.dart';

/// Resultado de subida de imágenes para el queue worker.
sealed class ImageUploaderResult {
  const ImageUploaderResult();
}

/// Todas las imágenes subidas exitosamente.
class ImageUploadSuccess extends ImageUploaderResult {
  const ImageUploadSuccess({required this.urls});
  final List<String> urls;
}

/// Error transitorio (conexión, timeout, servidor caído).
/// El item completo debe reintentarse, pero las URLs en [partialUrls]
/// (imágenes ya subidas exitosamente antes del fallo) NO deben reintentar
/// — el caller debería persistirlas para idempotencia.
class ImageUploadTransientError extends ImageUploaderResult {
  const ImageUploadTransientError({
    required this.reason,
    required this.failedPath,
    this.partialUrls = const [],
  });
  final String reason;
  final String failedPath;

  /// URLs subidas exitosamente antes del fallo (idempotencia en retry).
  final List<String> partialUrls;
}

/// Algunas imágenes tuvieron errores definitivos.
/// El reporte puede subirse, pero hay que notificar las imágenes perdidas.
class ImageUploadPartialSuccess extends ImageUploaderResult {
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

/// Sube imágenes usando [ImageUploadRepository] con clasificación de errores.
///
/// Este wrapper añade:
/// - Clasificación de errores (transitorio vs definitivo)
/// - Manejo especial para el queue worker (reintentar vs continuar)
///
/// La lógica de subida real (R2 o Storage) está en el repositorio inyectado.
class ImageUploader {
  ImageUploader({
    required ImageUploadRepository repository,
  }) : _repository = repository;

  final ImageUploadRepository _repository;

  /// Sube todas las imágenes del payload.
  ///
  /// Si [alreadyUploadedUrls] tiene N URLs, los primeros N elementos de
  /// [localPaths] se omiten (asumimos que ya se subieron en un intento
  /// anterior). El resultado mantiene la lista completa de URLs en orden:
  /// `[...alreadyUploadedUrls, ...newlyUploaded]`.
  ///
  /// Retorna:
  /// - [ImageUploadSuccess] si todas (las nuevas) se subieron OK.
  /// - [ImageUploadTransientError] si hay error de conexión. La lista
  ///   `partialUrls` incluye las URLs viejas + las nuevas exitosas hasta
  ///   el punto del fallo, para que el caller persista y no las re-suba.
  /// - [ImageUploadPartialSuccess] si algunas fallaron definitivamente.
  Future<ImageUploaderResult> uploadAll({
    required List<String> localPaths,
    required String reportLocalId,
    List<String> alreadyUploadedUrls = const [],
  }) async {
    final urls = List<String>.of(alreadyUploadedUrls);
    final skipped = <SkippedImage>[];

    // Reanudar desde donde quedó: omitir las imágenes ya subidas.
    final startIndex = alreadyUploadedUrls.length;

    for (var i = startIndex; i < localPaths.length; i++) {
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
          // Error transitorio: devolver las URLs subidas hasta acá para
          // que el caller las persista y no se re-suban en el retry.
          return ImageUploadTransientError(
            reason: reason,
            failedPath: localPath,
            partialUrls: List.unmodifiable(urls),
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

  /// Sube una imagen individual usando el repositorio.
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
      final result = await _repository.uploadImage(
        localPath: localPath,
        reportId: reportLocalId,
        index: index,
      );

      if (result.isSuccess) {
        return _SingleSuccess(url: result.value.remoteUrl);
      }

      // Clasificar el error del repositorio
      return _classifyFailure(result.error, localPath);
    } on SocketException catch (e) {
      // Sin conexión: transitorio
      return _SingleTransient(reason: 'Sin conexión: $e');
    } on TimeoutException catch (e) {
      // Timeout: transitorio
      return _SingleTransient(reason: 'Timeout: $e');
    } on FunctionException catch (e) {
      // Error de Edge Function
      return _classifyFunctionError(e, localPath);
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

  /// Clasifica errores de Failure del repositorio.
  _SingleResult _classifyFailure(Failure failure, String localPath) {
    // Errores definitivos por tipo
    if (failure is ImageTooLargeFailure) {
      return _SinglePermanent(reason: 'Imagen muy grande: $localPath');
    }
    if (failure is ImageFormatNotAllowedFailure) {
      return _SinglePermanent(reason: 'Formato no soportado: $localPath');
    }
    if (failure is SignedUploadFailure) {
      return _classifyProviderError(
        failure.statusCode ?? 0,
        failure.message,
        localPath,
      );
    }

    // Por defecto, tratar como transitorio para reintentar
    return _SingleTransient(reason: failure.message);
  }

  /// Clasifica errores HTTP del provider de storage.
  _SingleResult _classifyProviderError(
    int statusCode,
    String message,
    String localPath,
  ) {
    // Errores de servidor (5xx): transitorios
    if (statusCode >= 500) {
      return _SingleTransient(reason: 'Error servidor storage ($statusCode)');
    }

    // Service Unavailable, Bad Gateway, Gateway Timeout: transitorios
    if (statusCode == 502 || statusCode == 503 || statusCode == 504) {
      return _SingleTransient(reason: 'Storage no disponible ($statusCode)');
    }

    // Rate limit: transitorio
    if (statusCode == 429) {
      return _SingleTransient(reason: 'Rate limit storage');
    }

    // Payload too large: definitivo
    if (statusCode == 413) {
      return _SinglePermanent(reason: 'Imagen muy grande: $localPath');
    }

    // Unsupported media type: definitivo
    if (statusCode == 415) {
      return _SinglePermanent(reason: 'Formato no soportado: $localPath');
    }

    // Firma expirada o inválida: transitorio (pedir nuevo descriptor)
    if (statusCode == 403) {
      final lowerMessage = message.toLowerCase();
      if (lowerMessage.contains('expired') || lowerMessage.contains('signature')) {
        return _SingleTransient(reason: 'Firma expirada, reintentar');
      }
      return _SinglePermanent(reason: 'Acceso denegado storage: $localPath');
    }

    // Otros 4xx: definitivos
    if (statusCode >= 400 && statusCode < 500) {
      return _SinglePermanent(
        reason: 'Error cliente storage ($statusCode): $localPath',
      );
    }

    // Default: transitorio
    return _SingleTransient(reason: 'Error storage no clasificado ($statusCode)');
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
  _SingleResult _classifyFunctionError(FunctionException e, String localPath) {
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

    // Errores de request inválido: definitivos
    if (status == 400 || status == 403 || status == 404) {
      return _SinglePermanent(
        reason: 'Error de request sign-upload ($status): ${e.details}',
      );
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
