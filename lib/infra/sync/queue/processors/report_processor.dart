// lib/infra/sync/queue/processors/report_processor.dart
//
// RETIRADO (SYNC-26, mobile#42): los reportes y sus fotos salen por el motor
// nuevo (`lib/infra/sync/jobs/report_job_enqueuer.dart`) y el worker de fondo ya
// no registra este procesador. Queda hasta que #44 retire la cola vieja.
//
// Processor para la cola de upload de reportes.

import 'dart:io';

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../domain/repositories/image_upload_repository.dart';
import '../../../../domain/repositories/queue_repository.dart' as domain;
import '../../../logging/logger_port.dart';
import '../../../storage/hive_config.dart';
import '../../queue_worker/image_uploader.dart';
import '../base_queue_processor.dart';
import '../models/report_queue_item.dart';
import '../process_result.dart';
import '../queue_retry_policy.dart';
import '../queue_status.dart';
import '../submit_reporte_rejection.dart';

/// Processor para sincronización de reportes de piletería.
///
/// Prioridad: 1 (máxima — reportes son la entidad principal).
/// Usa QueueRetryPolicy.critical (unlimited retries).
///
/// Pipeline:
/// 1. Validar payload
/// 2. Upload imágenes via ImageUploader (signed URLs)
/// 3. Build RPC payload
/// 4. Llamar pileteria.submit_reporte
/// 5. Guardar mapping local→remoto
/// 6. Borrar imágenes locales
///
/// Un `success:false` del RPC se clasifica por SQLSTATE
/// (ver [SubmitReporteRejection]): los rechazos definitivos (clases 22 y 23,
/// y 42501) dejan el ítem en `failed` sin más reintentos y sin tocar el
/// teléfono; el resto se reintenta. Las URLs de las fotos ya subidas se
/// guardan en el ítem para que ningún reintento las suba de nuevo.
class ReportProcessor extends BaseQueueProcessor<ReportQueueItem> {
  ReportProcessor({
    required SupabaseClient supabase,
    required ImageUploadRepository imageUploadRepository,
    required LoggerPort logger,
    Box<dynamic>? mappingsBox,
  })  : _supabase = supabase,
        _imageUploadRepository = imageUploadRepository,
        _mappingsBox = mappingsBox,
        _log = logger,
        super(
          id: 'report',
          priority: 1,
          boxName: HiveBoxes.reportQueue,
          hiveTypeId: 70,
          retryPolicy: QueueRetryPolicy.critical,
          logger: logger,
        );

  final SupabaseClient _supabase;
  final ImageUploadRepository _imageUploadRepository;
  final LoggerPort _log;
  Box<dynamic>? _mappingsBox;

  @override
  Future<void> initialize() async {
    await super.initialize();
    _mappingsBox ??= await Hive.openBox<dynamic>(HiveBoxes.mappings);
  }

  @override
  List<ReportQueueItem> getPendingItems(Box<ReportQueueItem> box) {
    final items = <ReportQueueItem>[];
    final now = DateTime.now();

    for (final key in box.keys) {
      final item = box.get(key);
      if (item == null) continue;

      if (item.status == QueueStatus.pending) {
        items.add(item);
        continue;
      }

      if (item.status == QueueStatus.retrying) {
        final nextRetry = item.nextRetryAt;
        if (nextRetry == null || nextRetry.isBefore(now)) {
          items.add(item);
        }
      }
    }

    items.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return items;
  }

  @override
  Future<ProcessResult> processItem(ReportQueueItem item) async {
    try {
      await updateItemStatus(item, QueueStatus.processing);

      // 1. Validar payload
      if (item.payload.isEmpty) {
        await updateItemStatus(item, QueueStatus.failed, error: 'Payload vacío');
        return const ProcessFailure(reason: 'Payload vacío');
      }

      // 2. Deserializar payload
      final payload = domain.ReportUploadPayload.deserialize(item.payload);

      // 3. Upload imágenes (idempotente: reanuda desde imageUrls ya guardadas).
      final imageUploader = ImageUploader(repository: _imageUploadRepository);
      final imageResult = await imageUploader.uploadAll(
        localPaths: payload.fotosPaths,
        reportLocalId: payload.localId,
        alreadyUploadedUrls: item.imageUrls,
        alreadyMissingPaths: item.missingPhotoPaths,
      );

      final List<String> imageUrls;
      var missingPaths = item.missingPhotoPaths;
      switch (imageResult) {
        case ImageUploadTransientError(
              :final reason,
              :final failedPath,
              :final partialUrls,
              :final missingImages,
              :final isSessionExpired,
            ):
          // Persistir las URLs ya subidas antes del fallo para que el retry
          // no las vuelva a subir (evita duplicados huérfanos en Storage).
          final partialMissing = _paths(missingImages);
          if (partialUrls.length != item.imageUrls.length ||
              partialMissing.length != item.missingPhotoPaths.length) {
            await _persistPartialState(item, partialUrls, partialMissing);
            _log.info('Report partial upload state persisted', ctx: {
              'reporteLocalId': item.reporteLocalId,
              'partial_count': partialUrls.length,
              'total_count': payload.fotosPaths.length,
            });
          }
          if (isSessionExpired) {
            // Sesión vencida: no es red ni la foto. La política lo manda a
            // `pending` sin gastar un intento (y corta la corrida).
            throw SessionExpiredException(reason);
          }
          throw SocketException(
            'Error subiendo imagen ($failedPath): $reason',
          );
        case ImageUploadPermanentError(
              :final reason,
              :final failedPath,
              :final partialUrls,
              :final missingImages,
            ):
          // Foto con archivo que falló de forma definitiva: el reporte NO se
          // envía sin ella y NO se borra ningún archivo local. El ítem queda
          // `failed` con un motivo legible (se ve en Ajustes como «Fallidos»).
          final message = 'No se pudo subir una foto ($reason). '
              'El reporte no se envió y las fotos siguen en el teléfono.';
          await box?.put(
            item.clientLocalId,
            item.copyWith(
              status: QueueStatus.failed,
              lastError: message,
              attemptCount: item.attemptCount + 1,
              imageUrls: partialUrls,
              missingPhotoPaths: _paths(missingImages),
            ),
          );
          _log.warn('Report upload failed: photo rejected, report not sent',
              ctx: {
                'reporteLocalId': item.reporteLocalId,
                'failedPath': failedPath,
                'reason': reason,
              });
          return ProcessFailure(reason: message, shouldNotify: true);
        case ImageUploadSuccess(:final urls):
          imageUrls = urls;
          // Si el RPC falla después, el reintento no vuelve a subir nada.
          if (urls.length != item.imageUrls.length) {
            await _persistPartialState(item, urls, item.missingPhotoPaths);
          }
        case ImageUploadPartialSuccess(:final urls, :final skippedImages):
          // Fotos sin archivo (ausente o vacío): no hay nada que esperar. El
          // reporte sale sin ellas y queda registrado cuáles faltaron, en el
          // ítem y en el log.
          imageUrls = urls;
          missingPaths = _paths(skippedImages);
          if (urls.length != item.imageUrls.length ||
              missingPaths.length != item.missingPhotoPaths.length) {
            await _persistPartialState(item, urls, missingPaths);
          }
          _log.warn('Report sent without photos whose file is missing', ctx: {
            'reporteLocalId': item.reporteLocalId,
            'missingCount': skippedImages.length,
            'missing': [
              for (final s in skippedImages) '${s.localPath} (${s.reason})',
            ],
          });
      }

      // 4. Build y enviar RPC
      final rpcPayload = _buildRpcPayload(payload, imageUrls);
      var response = await _submit(rpcPayload);

      if (response['success'] != true) {
        var rejection = SubmitReporteRejection.fromResponse(response);

        // Dos corridas enviaron el mismo reporte a la vez y la otra ganó la
        // clave: no es un rechazo. Una llamada más responde «ya estaba».
        if (rejection.isKeyConflict) {
          _log.info('submit_reporte: key conflict, calling once more', ctx: {
            'reporteLocalId': item.reporteLocalId,
          });
          response = await _submit(rpcPayload);
          if (response['success'] != true) {
            rejection = SubmitReporteRejection.fromResponse(response);
          }
        }

        if (response['success'] != true) {
          if (rejection.isDefinitive) {
            return _failDefinitively(item, rejection);
          }
          // Transitorio (o el conflicto de clave persiste): se reintenta con
          // backoff; las fotos ya subidas no se vuelven a subir.
          throw Exception('RPC returned success=false: $response');
        }
      }

      final remoteId = response['reporte_id'] as int;
      final alreadyExists = response['already_exists'] as bool? ?? false;

      // 5. Guardar mapping y marcar completado
      await _mappingsBox?.put(
        'report_${item.reporteLocalId}',
        remoteId.toString(),
      );

      // 6. Borrar del teléfono solo las fotos cuya subida quedó confirmada
      // (las ausentes ya no existen; no hay nada que borrar).
      final uploadedPaths = payload.fotosPaths
          .where((p) => !missingPaths.contains(p))
          .take(imageUrls.length)
          .toList();
      await _deleteLocalImages(uploadedPaths);

      await markCompleted(item);

      _log.info('Report uploaded', ctx: {
        'reporteLocalId': item.reporteLocalId,
        'remoteId': remoteId,
        'alreadyExists': alreadyExists,
      });

      return ProcessSuccess(
        alreadyExisted: alreadyExists,
        remoteId: remoteId.toString(),
      );
    } catch (e) {
      return handleException(item, e);
    }
  }

  Future<Map<String, dynamic>> _submit(Map<String, dynamic> params) async {
    final result =
        await _supabase.schema('pileteria').rpc('submit_reporte', params: params);
    return Map<String, dynamic>.from(result as Map);
  }

  /// El servidor rechazó el reporte de forma definitiva: queda `failed`, con
  /// el motivo en lenguaje llano y sin más reintentos. No se borra nada del
  /// teléfono (ni fotos ni datos): se puede reintentar o exportar desde
  /// Ajustes.
  Future<ProcessResult> _failDefinitively(
    ReportQueueItem item,
    SubmitReporteRejection rejection,
  ) async {
    final message = rejection.userMessage;
    await updateItemStatus(
      item,
      QueueStatus.failed,
      error: message,
      attemptCount: item.attemptCount + 1,
    );
    _log.warn('Report rejected by server, not retrying', ctx: {
      'reporteLocalId': item.reporteLocalId,
      'sqlState': rejection.sqlState,
      'serverMessage': rejection.serverMessage,
    });
    return ProcessFailure(reason: message, shouldNotify: true);
  }

  @override
  Future<void> updateItemStatus(
    ReportQueueItem item,
    QueueStatus status, {
    String? error,
    int? attemptCount,
    DateTime? nextRetryAt,
  }) async {
    final updated = item.copyWith(
      status: status,
      lastError: error,
      attemptCount: attemptCount ?? item.attemptCount,
      nextRetryAt: nextRetryAt,
      processingStartedAt:
          status == QueueStatus.processing ? DateTime.now() : null,
    );
    await box?.put(item.clientLocalId, updated);
  }

  @override
  Future<void> dispose() async {
    await _mappingsBox?.close();
    _mappingsBox = null;
    await super.dispose();
  }

  /// Persiste las URLs subidas exitosamente y las fotos sin archivo en el
  /// item de cola, para que el retry reanude desde ahí y no re-suba las mismas
  /// imágenes.
  Future<void> _persistPartialState(
    ReportQueueItem item,
    List<String> partialUrls,
    List<String> missingPaths,
  ) async {
    // Parte de lo que hay en la box (ya en `processing`), no de `item`.
    final current = box?.get(item.clientLocalId) ?? item;
    final updated = current.copyWith(
      imageUrls: partialUrls,
      missingPhotoPaths: missingPaths,
    );
    await box?.put(item.clientLocalId, updated);
    // `handleException` y `updateItemStatus` copian desde `item`: sin esto
    // las URLs ya subidas y el registro de fotos sin archivo se pisarían al
    // programar el reintento (D-06).
    item.imageUrls = partialUrls;
    item.missingPhotoPaths = missingPaths;
  }

  List<String> _paths(List<SkippedImage> images) =>
      [for (final i in images) i.localPath];

  // ════════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ════════════════════════════════════════════════════════════════════════════

  Map<String, dynamic> _buildRpcPayload(
    domain.ReportUploadPayload payload,
    List<String> imageUrls,
  ) {
    return {
      'p_piscina_id': int.tryParse(payload.piscinaId) ?? 0,
      'p_client_local_id': payload.localId,
      'p_estado': _estadoPiscinaToString(payload.estadoPiscina),
      'p_observaciones': payload.observacionGeneral,
      'p_realizado_en': payload.fechaVisita.toIso8601String(),
      'p_mediciones': payload.mediciones
          .where((m) => m.medicionTipoId != 6)
          .map((m) => {
                'medicion_tipo_id': m.medicionTipoId,
                'valor_decimal': m.valorNumerico,
                'valor_entero': null,
                'valor_enum': m.valorEnum,
              })
          .toList(),
      'p_tareas': payload.tareas
          .map((t) => {
                'tarea_id': int.tryParse(t.tareaId) ?? 0,
                'observacion': t.observacion,
              })
          .toList(),
      'p_items': payload.productos
          .map((p) => {
                'item_id': int.tryParse(p.productoId) ?? 0,
                'cantidad': p.cantidad,
                'precio_unitario': null,
                'marca_snapshot': null,
              })
          .toList(),
      'p_imagenes': imageUrls.map((url) => {'url': url}).toList(),
    };
  }

  String _estadoPiscinaToString(int? estado) {
    return switch (estado) {
      0 => 'muy_malo',
      1 => 'malo',
      2 => 'regular',
      3 => 'bueno',
      4 => 'excelente',
      _ => 'regular',
    };
  }

  Future<void> _deleteLocalImages(List<String> localPaths) async {
    for (final path in localPaths) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // No es crítico
      }
    }
  }
}
