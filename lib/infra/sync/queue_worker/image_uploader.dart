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
    this.missingImages = const [],
    this.isSessionExpired = false,
  });
  final String reason;
  final String failedPath;

  /// True si el fallo es «sesión vencida» (401 de `sign-upload`): no es un
  /// problema de red ni de la foto. El caller no debe gastar un intento ni
  /// marcar el ítem como fallido: vuelve a `pending` y espera una sesión nueva.
  final bool isSessionExpired;

  /// URLs subidas exitosamente antes del fallo (idempotencia en retry).
  final List<String> partialUrls;

  /// Fotos cuyo archivo no existe o está vacío (acumuladas, incluidas las de
  /// intentos anteriores): el caller las persiste para no contarlas de nuevo.
  final List<SkippedImage> missingImages;
}

/// Una foto falló de forma definitiva (por ejemplo, excede el tope o el
/// almacenamiento la rechaza) **pero su archivo existe**: todavía se puede
/// subir en algún momento. El reporte NO debe enviarse sin ella ni se debe
/// borrar ningún archivo local.
class ImageUploadPermanentError extends ImageUploaderResult {
  const ImageUploadPermanentError({
    required this.reason,
    required this.failedPath,
    this.partialUrls = const [],
    this.missingImages = const [],
  });
  final String reason;
  final String failedPath;

  /// URLs subidas exitosamente antes del fallo.
  final List<String> partialUrls;

  /// Fotos cuyo archivo no existe o está vacío (acumuladas).
  final List<SkippedImage> missingImages;
}

/// Algunas fotos no tienen archivo (ya no existe o está vacío): no hay nada
/// que esperar. El reporte puede enviarse sin ellas, pero hay que dejar
/// registrado cuáles faltaron.
class ImageUploadPartialSuccess extends ImageUploaderResult {
  const ImageUploadPartialSuccess({
    required this.urls,
    required this.skippedImages,
  });
  final List<String> urls;

  /// Fotos sin archivo (acumuladas, incluidas las de intentos anteriores).
  final List<SkippedImage> skippedImages;
}

/// Foto omitida porque su archivo no existe o está vacío.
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
/// - Manejo especial para el queue worker (reintentar, cortar o registrar que falta el archivo)
///
/// La lógica de subida real (R2 o Storage) está en el repositorio inyectado.
class ImageUploader {
  ImageUploader({
    required ImageUploadRepository repository,
  }) : _repository = repository;

  final ImageUploadRepository _repository;

  /// Sube todas las imágenes del payload.
  ///
  /// [alreadyMissingPaths] son las fotos que en un intento anterior se
  /// comprobó que no tienen archivo: se excluyen del recorrido para que la
  /// reanudación por posición siga alineada con [alreadyUploadedUrls].
  ///
  /// Si [alreadyUploadedUrls] tiene N URLs, las primeras N fotos (sin contar
  /// las ausentes) se omiten: ya se subieron en un intento anterior. El
  /// resultado mantiene la lista completa de URLs en orden:
  /// `[...alreadyUploadedUrls, ...newlyUploaded]`.
  ///
  /// Retorna:
  /// - [ImageUploadSuccess] si todas se subieron OK.
  /// - [ImageUploadPartialSuccess] si todas las que tienen archivo se
  ///   subieron y alguna no tiene archivo (ausente o vacío).
  /// - [ImageUploadTransientError] si hay error de conexión: el reporte
  ///   completo se reintenta más tarde.
  /// - [ImageUploadPermanentError] si una foto con archivo falló de forma
  ///   definitiva: el reporte no debe enviarse ni borrarse ningún archivo.
  Future<ImageUploaderResult> uploadAll({
    required List<String> localPaths,
    required String reportLocalId,
    List<String> alreadyUploadedUrls = const [],
    List<String> alreadyMissingPaths = const [],
  }) async {
    final urls = List<String>.of(alreadyUploadedUrls);
    final missing = <SkippedImage>[
      for (final p in alreadyMissingPaths)
        SkippedImage(localPath: p, reason: _missingReason(p)),
    ];

    final toUpload =
        localPaths.where((p) => !alreadyMissingPaths.contains(p)).toList();

    // Reanudar desde donde quedó: omitir las imágenes ya subidas.
    final startIndex = alreadyUploadedUrls.length;

    for (var i = startIndex; i < toUpload.length; i++) {
      final localPath = toUpload[i];

      final result = await _uploadSingle(
        localPath: localPath,
        reportLocalId: reportLocalId,
        index: i,
      );

      switch (result) {
        case _SingleSuccess(:final url):
          urls.add(url);
        case _SingleMissing(:final reason):
          // Sin archivo: nada que esperar. Se registra y se sigue.
          missing.add(SkippedImage(localPath: localPath, reason: reason));
        case _SingleTransient(:final reason, :final isSessionExpired):
          // Error transitorio: devolver las URLs subidas hasta acá para
          // que el caller las persista y no se re-suban en el retry.
          return ImageUploadTransientError(
            reason: reason,
            failedPath: localPath,
            partialUrls: List.unmodifiable(urls),
            missingImages: List.unmodifiable(missing),
            isSessionExpired: isSessionExpired,
          );
        case _SinglePermanent(:final reason):
          // Error definitivo con el archivo presente: se corta. El reporte
          // no se envía sin esa foto y los archivos no se borran.
          return ImageUploadPermanentError(
            reason: reason,
            failedPath: localPath,
            partialUrls: List.unmodifiable(urls),
            missingImages: List.unmodifiable(missing),
          );
      }
    }

    if (missing.isEmpty) {
      return ImageUploadSuccess(urls: urls);
    }
    return ImageUploadPartialSuccess(urls: urls, skippedImages: missing);
  }

  static String _missingReason(String path) =>
      'Archivo no existe o está vacío: $path';

  /// Cantidad total de pedidos de firma por foto ante un 403 del
  /// almacenamiento: el primero más un reintento con firma nueva.
  static const int _maxAttemptsOn403 = 2;

  /// Sube una imagen individual usando el repositorio.
  ///
  /// Un 403 del almacenamiento se reintenta con una firma nueva (cada
  /// llamada al repositorio la pide de nuevo) antes de darlo por definitivo.
  Future<_SingleResult> _uploadSingle({
    required String localPath,
    required String reportLocalId,
    required int index,
  }) async {
    final file = File(localPath);

    // Archivo no existe o vacío: no hay nada que esperar.
    if (!file.existsSync() || await file.length() == 0) {
      return _SingleMissing(reason: _missingReason(localPath));
    }

    late _SingleResult result;
    for (var attempt = 1; attempt <= _maxAttemptsOn403; attempt++) {
      result = await _uploadOnce(
        localPath: localPath,
        reportLocalId: reportLocalId,
        index: index,
      );
      final retryWithNewSignature =
          result is _SinglePermanent && result.retryWithNewSignature;
      if (!retryWithNewSignature) return result;
    }
    return result;
  }

  Future<_SingleResult> _uploadOnce({
    required String localPath,
    required String reportLocalId,
    required int index,
  }) async {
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
      return _SinglePermanent(
        reason: 'Acceso denegado storage: $localPath',
        retryWithNewSignature: true,
      );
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
        reason: 'Error permisos/config Storage ($statusCode): $e',
        retryWithNewSignature: statusCode == 403,
      );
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

    // Auth error: la sesión venció. No es red ni la foto: el caller deja el
    // ítem en `pending` sin gastar un intento.
    if (status == 401) {
      return _SingleTransient(
        reason: 'Auth expirado sign-upload',
        isSessionExpired: true,
      );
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
  _SingleTransient({required this.reason, this.isSessionExpired = false});
  final String reason;
  final bool isSessionExpired;
}

/// La foto existe pero el almacenamiento (o la validación) la rechazó.
class _SinglePermanent extends _SingleResult {
  _SinglePermanent({required this.reason, this.retryWithNewSignature = false});
  final String reason;

  /// 403 del almacenamiento: se reintenta con firma nueva antes de darlo por
  /// definitivo.
  final bool retryWithNewSignature;
}

/// El archivo de la foto no existe o está vacío.
class _SingleMissing extends _SingleResult {
  _SingleMissing({required this.reason});
  final String reason;
}
