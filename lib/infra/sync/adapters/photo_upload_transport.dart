// lib/infra/sync/adapters/photo_upload_transport.dart
//
// Subidor de fotos del motor nuevo (SYNC-23, mobile#67): el [JobTransport] del
// carril de fotos. Pide la firma a `sign-upload` v3, hace el `PUT` leyendo el
// archivo del disco por partes y confirma. El motor no conoce Supabase ni R2.
//
// Cubre:
// - D-04: una foto nunca se omite en silencio. Cada falla se clasifica por
//   código: se reintenta o queda inválida, visible y con su motivo.
// - D-06: la subida es idempotente. El servidor arma una clave determinística;
//   repetir una foto ya subida termina en «ya estaba».
// - D-14: el archivo no se carga entero en memoria y toda llamada tiene tiempo
//   máximo.
// - D-27: la ruta del archivo es relativa a la carpeta de documentos.
//
// **El trabajo no borra el archivo.** Lo borra la limpieza (mobile#68), solo
// cuando el servidor informó la foto vinculada a su reporte.

import 'dart:async';
import 'dart:io';

import 'package:sync_engine/sync_engine.dart';

import 'object_put_client.dart';
import 'photo_job_payload.dart';
import 'photo_replacement.dart';
import 'sign_upload_client.dart';
import 'sign_upload_failure_classifier.dart';

/// Tiempo máximo de cada pedido a `sign-upload` (firmar y confirmar). El `PUT`
/// tiene su propio tiempo sin avanzar ([HttpObjectPutClient.idleTimeout]).
const Duration defaultSignUploadTimeout = Duration(seconds: 30);

/// [JobTransport] de los trabajos de tipo [JobType.photo].
///
/// Pasos (cada uno se puede repetir sin efectos secundarios):
///
/// 1. **Firmar** (`accion: "subir"`) con los datos que el trabajo guardó al
///    capturar. No abre el archivo para pedirlo. El servidor responde «subí
///    acá» o «ya está subida»; en el segundo caso el trabajo queda hecho
///    aunque el archivo local ya no exista (T-26).
/// 2. **Subir**: un solo `PUT`, con el archivo leído por partes y el tamaño
///    exacto declarado. Solo si el servidor pidió subir y el archivo falta o
///    está vacío, la foto es inválida.
/// 3. **Confirmar** (`accion: "confirmar"`). Acá la foto queda hecha.
///
/// Una foto que **reemplaza** a otra («Sacar de nuevo», mobile#147) primero le
/// pide al servidor el reemplazo ([replaceOnServer]). Si la original ya había
/// llegado, la nueva no se sube: el trabajo queda hecho con el estado
/// [originalArrivedState] y se avisa por [onOriginalArrived].
///
/// El avance (bytes enviados y total) sale por [send]`(onProgress:)` y, si se
/// dio [progress], también por el puerto de avisos como `active` del último
/// aviso del motor.
final class PhotoUploadTransport implements JobTransport {
  PhotoUploadTransport({
    required SignUploadApi api,
    required ObjectPutClient putClient,
    required PhotoPaths paths,
    required SessionPort session,
    SyncProgressPort? progress,
    Duration signTimeout = defaultSignUploadTimeout,
    void Function(SignUploadException error)? onPermissionDenied,
    OriginalArrivedHandler? onOriginalArrived,
  }) : assert(
         signTimeout > Duration.zero,
         'el tiempo máximo tiene que ser mayor a 0',
       ),
       _api = api,
       _putClient = putClient,
       _paths = paths,
       _session = session,
       _progress = progress,
       _signTimeout = signTimeout,
       _onPermissionDenied = onPermissionDenied,
       _onOriginalArrived = onOriginalArrived;

  final SignUploadApi _api;
  final ObjectPutClient _putClient;
  final PhotoPaths _paths;
  final SessionPort _session;
  final SyncProgressPort? _progress;
  final Duration _signTimeout;
  final void Function(SignUploadException error)? _onPermissionDenied;
  final OriginalArrivedHandler? _onOriginalArrived;

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    if (job.type != JobType.photo) {
      throw ArgumentError.value(
        job.type,
        'job.type',
        'PhotoUploadTransport solo envía fotos',
      );
    }

    final PhotoJobPayload payload;
    final File file;
    try {
      payload = PhotoJobPayload.fromJson(job.payload);
      file = File(await _paths.resolve(payload.relativePath));
    } on FormatException catch (e) {
      return JobInvalid(
        error: JobError(
          code: 'payload_invalido',
          message: 'Los datos de esta foto están dañados (${e.message}). '
              'Avisá a soporte.',
        ),
      );
    }

    // El piletero eligió enviar el reporte sin esta foto: no se sube nada, solo
    // se le avisa al servidor que se descarta.
    if (payload.discard) return _discard(payload, job);

    // Se mide el archivo de ahora (si está): es lo que se declara y lo que se
    // sube. Si falta, vale el tamaño de la captura, que alcanza para saber si
    // el servidor ya la tiene.
    final int declaredBytes;
    final bool fileExists;
    try {
      fileExists = await file.exists();
      declaredBytes = fileExists ? await file.length() : payload.bytes;
    } on FileSystemException catch (e) {
      return _fileUnreadable(e);
    }

    try {
      // Antes de subir nada: el servidor tiene que dejar de esperar la vieja.
      if (payload.replaces.isNotEmpty) {
        try {
          final original = await replaceOnServer(
            api: _api,
            payload: payload,
            bytes: declaredBytes > 0 ? declaredBytes : payload.bytes,
            timeout: _signTimeout,
          );
          if (original != null) {
            await _tellOriginalArrived(job.ownerId, payload, original);
            return JobDone(
              result: {
                'estado': originalArrivedState,
                originalPhotoIdKey: original.photoId,
              },
            );
          }
        } on Object catch (error, stack) {
          return _classifyFailure(error, stack, job);
        }
      }

      // Sin archivo y sin tamaño no se puede pedir la firma. Pasa cuando un
      // envío perdido se vuelve a armar desde el borrador después de que la
      // limpieza borrara una foto confirmada (mobile#152).
      if (!fileExists && declaredBytes <= 0) {
        return _askIfUploaded(payload, job);
      }

      // Paso 1: firmar.
      final SignUploadReply reply;
      try {
        reply = await _api
            .requestUpload(
              photoId: payload.photoId,
              reportLocalId: payload.reportLocalId,
              bytes: declaredBytes,
              mimeType: payload.mimeType,
            )
            .timeout(_signTimeout);
      } on Object catch (error, stack) {
        return _classifyFailure(error, stack, job);
      }

      switch (reply) {
        case SignUploadAlreadyUploaded():
          return const JobDone(
            alreadyExisted: true,
            result: {'estado': 'ya_subida'},
          );
        case final SignUploadUpload upload:
          // Paso 2: subir.
          if (!fileExists) return _fileGone;
          if (declaredBytes == 0) {
            return const JobInvalid(
              error: JobError(
                code: 'archivo_vacio',
                message: 'El archivo de esta foto está vacío. Sacala de nuevo '
                    'o descartala.',
              ),
            );
          }
          final putFailure = await _put(
            job: job,
            upload: upload,
            file: file,
            length: declaredBytes,
            onProgress: onProgress,
          );
          if (putFailure != null) return putFailure;
      }

      // Paso 3: confirmar. La foto queda hecha acá, no al terminar el `PUT`.
      final ConfirmedState confirmed;
      try {
        confirmed = await _api
            .confirm(photoId: payload.photoId)
            .timeout(_signTimeout);
      } on Object catch (error, stack) {
        return _classifyFailure(error, stack, job);
      }
      return JobDone(result: {'estado': confirmed.wireName});
    } finally {
      _publishActive(job, null);
    }
  }

  static const JobInvalid _fileGone = JobInvalid(
    error: JobError(
      code: 'archivo_no_encontrado',
      message: 'El archivo de esta foto ya no está en el teléfono y el '
          'servidor no la tiene. Sacala de nuevo o descartala.',
    ),
  );

  /// Pregunta con «confirmar», que no necesita el archivo ni anota nada de una
  /// foto que el servidor no conoce.
  Future<JobResult> _askIfUploaded(PhotoJobPayload payload, SyncJob job) async {
    try {
      final confirmed = await _api
          .confirm(photoId: payload.photoId)
          .timeout(_signTimeout);
      return JobDone(
        alreadyExisted: true,
        result: {'estado': confirmed.wireName},
      );
    } on Object catch (error, stack) {
      if (error is SignUploadException && error.code == 'no_encontrada') {
        return _fileGone;
      }
      return _classifyFailure(error, stack, job);
    }
  }

  /// Hace el `PUT`. Devuelve `null` si hay que seguir a confirmar, o el
  /// resultado con el que termina el trabajo.
  Future<JobResult?> _put({
    required SyncJob job,
    required SignUploadUpload upload,
    required File file,
    required int length,
    required TransferProgress? onProgress,
  }) async {
    FileSystemException? fileError;
    var sent = 0;
    var lastPercent = -1;

    void report() {
      onProgress?.call(sent, length);
      final percent = (sent * 100) ~/ length;
      if (percent != lastPercent) {
        lastPercent = percent;
        _publishActive(job, _Transfer(sent, length));
      }
    }

    // El archivo se lee por partes (`openRead`, 64 KiB) y a medida que el
    // socket las acepta: memoria constante sin importar cuánto pese. Se cuenta
    // lo leído para detectar que el archivo cambió después de medirlo.
    Stream<List<int>> body() async* {
      try {
        await for (final chunk in file.openRead()) {
          if (sent + chunk.length > length) throw const _FileChanged();
          sent += chunk.length;
          report();
          yield chunk;
        }
      } on FileSystemException catch (e) {
        fileError = e;
        rethrow;
      }
      if (sent != length) throw const _FileChanged();
    }

    report();
    final int status;
    try {
      status = await _putClient.put(
        url: upload.url,
        headers: upload.headers,
        body: body(),
        contentLength: length,
      );
    } on _FileChanged {
      return const JobRetry(
        error: JobError(
          code: 'archivo_cambio',
          message: 'El archivo de la foto cambió mientras se subía. Se '
              'vuelve a intentar.',
        ),
      );
    } on Object catch (error) {
      final unreadable = fileError;
      if (unreadable != null) return _fileUnreadable(unreadable);
      final network = classifyNetworkError(error);
      if (network != null) return network;
      rethrow;
    }
    return classifyPutStatus(status);
  }

  /// Un aviso que no se pudo guardar no cambia lo que pasó con la foto.
  Future<void> _tellOriginalArrived(
    String ownerId,
    PhotoJobPayload payload,
    ReplacedPhoto original,
  ) async {
    try {
      await _onOriginalArrived?.call(ownerId, payload, original);
    } on Object {
      return;
    }
  }

  Future<JobResult> _discard(PhotoJobPayload payload, SyncJob job) async {
    try {
      await _api.discard(photoId: payload.photoId).timeout(_signTimeout);
    } on Object catch (error, stack) {
      return _classifyFailure(error, stack, job);
    }
    return const JobDone(result: {'estado': 'descartada'});
  }

  JobResult _classifyFailure(Object error, StackTrace stack, SyncJob job) {
    if (error is SignUploadException) {
      return classifySignUploadError(
        error,
        hasSession: _session.currentUserId != null,
        // «Una sola vez»: la repetición es la que sigue a un intento que ya
        // terminó en `tamano_no_coincide` (el trabajo lo guardó como su último
        // error).
        sizeMismatchRepeated: job.lastError?.code == sizeMismatchCode,
        onPermissionDenied: _onPermissionDenied,
      );
    }
    final network = classifyNetworkError(error);
    if (network != null) return network;
    // Un error que no es ni del servidor ni de la red es un bug: se deja
    // pasar al motor, que devuelve el trabajo a `pending` y lo informa.
    Error.throwWithStackTrace(error, stack);
  }

  JobRetry _fileUnreadable(FileSystemException error) => JobRetry(
    error: JobError(
      code: 'archivo_ilegible',
      message: 'No se pudo leer el archivo de la foto '
          '(${error.osError?.message ?? error.message}). Se reintenta.',
    ),
  );

  /// Avisa por el puerto la transferencia en curso (o `null` al terminar),
  /// sin pisar lo que el motor ya dijo de la cola.
  void _publishActive(SyncJob job, _Transfer? transfer) {
    final port = _progress;
    if (port == null) return;
    final current = port.latest ?? const SyncProgress();
    final active = transfer == null
        ? null
        : ActiveTransfer(
            jobId: job.id,
            type: job.type,
            group: job.group,
            sentBytes: transfer.sent,
            totalBytes: transfer.total,
          );
    if (transfer == null && current.active == null) return;
    port.publish(
      SyncProgress(
        phase: current.phase,
        pendingJobs: current.pendingJobs,
        invalidJobs: current.invalidJobs,
        pendingBytes: current.pendingBytes,
        pendingPhotos: current.pendingPhotos,
        active: active,
        lastFullSyncAt: current.lastFullSyncAt,
      ),
    );
  }
}

final class _Transfer {
  const _Transfer(this.sent, this.total);

  final int sent;
  final int total;
}

/// El archivo no pesa lo que se midió: lo tocaron entre medir y subir.
final class _FileChanged implements Exception {
  const _FileChanged();
}
