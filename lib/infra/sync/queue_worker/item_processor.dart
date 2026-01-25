// lib/infra/sync/queue_worker/item_processor.dart
//
// Procesador de items individuales de la cola.

import 'dart:async';
import 'dart:io';

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/repositories/queue_repository.dart' as domain;
import '../../storage/adapters/adapters.dart';
import '../../storage/worker_supabase_client.dart';
import 'image_uploader.dart';
import 'worker_state.dart';

/// Procesa items individuales de la cola.
class ItemProcessor {
  ItemProcessor({
    required this.supabase,
  }) : _imageUploader = ImageUploader(supabase: supabase);

  final SupabaseClient supabase;
  final ImageUploader _imageUploader;

  /// Callback para notificar imágenes omitidas por error definitivo.
  /// Permite que el worker muestre notificaciones al usuario.
  void Function(List<SkippedImage> skipped)? onImagesSkipped;

  /// Procesa un item individual.
  ///
  /// Retorna el resultado del intento.
  Future<UploadAttemptResult> process({
    required QueueItemModel item,
    required Box<QueueItemModel> queueBox,
    required Box<dynamic> mappingsBox,
  }) async {
    try {
      // Marcar como uploading
      await _updateStatus(queueBox, item, QueueItemStatus.uploading);

      // Validar payload
      if (item.payload.isEmpty) {
        await _markFailed(queueBox, item, 'Payload vacío');
        return const UploadPermanentFailure(reason: 'Payload vacío');
      }

      // Deserializar payload
      final payload = domain.ReportUploadPayload.deserialize(item.payload);

      // 1. Subir imágenes
      final imageResult = await _imageUploader.uploadAll(
        localPaths: payload.fotosPaths,
        reportLocalId: payload.localId,
      );

      // Manejar resultado de imágenes
      final List<String> imageUrls;
      switch (imageResult) {
        case ImageUploadTransientError(:final reason, :final failedPath):
          // Error transitorio: reintentar todo el item
          return _handleTransient(
            queueBox,
            item,
            'Error subiendo imagen ($failedPath): $reason',
          );
        case ImageUploadSuccess(:final urls):
          imageUrls = urls;
        case ImageUploadPartialSuccess(:final urls, :final skippedImages):
          imageUrls = urls;
          // Notificar imágenes omitidas
          onImagesSkipped?.call(skippedImages);
          // Log para debugging
          for (final skipped in skippedImages) {
            // ignore: avoid_print
            print('[ItemProcessor] Imagen omitida: ${skipped.localPath} - ${skipped.reason}');
          }
      }

      // 2. Enviar via RPC
      final rpcPayload = _buildRpcPayload(payload, imageUrls);

      final result = await supabase
          .schema('pileteria')
          .rpc('submit_reporte', params: rpcPayload);

      final response = result as Map<String, dynamic>;

      if (response['success'] != true) {
        throw Exception('RPC returned success=false: $response');
      }

      final remoteId = response['reporte_id'] as int;
      final alreadyExists = response['already_exists'] as bool? ?? false;

      // 3. Guardar mapeo y marcar completado
      await mappingsBox.put('report_${item.localId}', remoteId.toString());

      final completed = item.copyWith(
        status: QueueItemStatus.completed,
        remoteId: remoteId.toString(),
        lastAttemptAt: DateTime.now(),
      );
      await queueBox.put(item.id, completed);

      // 4. Eliminar imágenes locales ya subidas
      await _deleteLocalImages(payload.fotosPaths);

      return UploadSuccess(remoteId: remoteId, alreadyExists: alreadyExists);

    } on SocketException catch (e) {
      return _handleTransient(queueBox, item, 'Sin conexión: $e');
    } on TimeoutException catch (e) {
      return _handleTransient(queueBox, item, 'Timeout: $e');
    } on PostgrestException catch (e) {
      return _handlePostgrest(queueBox, item, e);
    } catch (e) {
      return _handleUnknown(queueBox, item, e.toString());
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // BUILD RPC PAYLOAD
  // ══════════════════════════════════════════════════════════════════════════

  Map<String, dynamic> _buildRpcPayload(
    domain.ReportUploadPayload payload,
    List<String> imageUrls,
  ) {
    return {
      'p_piscina_id': int.tryParse(payload.piscinaId) ?? 0,
      'p_client_local_id': payload.localId,
      'p_estado': 'enviado',
      'p_observaciones': payload.observacionGeneral,
      'p_realizado_en': payload.fechaVisita.toIso8601String(),
      'p_mediciones': payload.mediciones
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

  // ══════════════════════════════════════════════════════════════════════════
  // ERROR HANDLING
  // ══════════════════════════════════════════════════════════════════════════

  Future<UploadAttemptResult> _handleTransient(
    Box<QueueItemModel> queueBox,
    QueueItemModel item,
    String error,
  ) async {
    final delay = _calculateBackoff(item.retryCount);

    final updated = item.copyWith(
      status: QueueItemStatus.retrying,
      retryCount: item.retryCount + 1,
      nextRetryAt: DateTime.now().add(delay),
      lastAttemptAt: DateTime.now(),
      errorMessage: error,
    );
    await queueBox.put(item.id, updated);

    return UploadRetryLater(reason: error, delay: delay);
  }

  Future<UploadAttemptResult> _handlePostgrest(
    Box<QueueItemModel> queueBox,
    QueueItemModel item,
    PostgrestException e,
  ) async {
    // 409 Conflict: idempotencia
    if (e.code == '409' || e.message.contains('already exists')) {
      final completed = item.copyWith(
        status: QueueItemStatus.completed,
        lastAttemptAt: DateTime.now(),
      );
      await queueBox.put(item.id, completed);
      return const UploadSuccess(remoteId: 0, alreadyExists: true);
    }

    // 401: intentar refresh
    if (e.code == '401') {
      try {
        final refreshed = await WorkerSupabaseClient.refreshSession();
        if (refreshed) {
          return _handleTransient(queueBox, item, 'Auth refresh');
        }
      } catch (_) {}
      return _handleTransient(queueBox, item, 'Auth error');
    }

    // 400, 404, 422: permanentes
    if (e.code == '400' || e.code == '404' || e.code == '422') {
      await _markFailed(queueBox, item, e.toString());
      return UploadPermanentFailure(reason: e.toString());
    }

    return _handleTransient(queueBox, item, e.toString());
  }

  Future<UploadAttemptResult> _handleUnknown(
    Box<QueueItemModel> queueBox,
    QueueItemModel item,
    String error,
  ) async {
    if (item.retryCount >= item.maxRetries) {
      await _markFailed(queueBox, item, error);
      return UploadPermanentFailure(reason: error);
    }
    return _handleTransient(queueBox, item, error);
  }

  Future<void> _updateStatus(
    Box<QueueItemModel> queueBox,
    QueueItemModel item,
    QueueItemStatus status,
  ) async {
    final updated = item.copyWith(
      status: status,
      lastAttemptAt: DateTime.now(),
    );
    await queueBox.put(item.id, updated);
  }

  Future<void> _markFailed(
    Box<QueueItemModel> queueBox,
    QueueItemModel item,
    String error,
  ) async {
    final failed = item.copyWith(
      status: QueueItemStatus.failed,
      lastAttemptAt: DateTime.now(),
      errorMessage: error,
    );
    await queueBox.put(item.id, failed);
  }

  Duration _calculateBackoff(int retryCount) {
    // 30s, 60s, 120s, 240s, 300s (max 5min)
    const baseSeconds = 30;
    final multiplier = 1 << retryCount; // 2^retryCount
    final seconds = (baseSeconds * multiplier).clamp(30, 300);
    return Duration(seconds: seconds);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CLEANUP
  // ══════════════════════════════════════════════════════════════════════════

  /// Elimina las imágenes locales después de subirlas exitosamente.
  /// 
  /// No lanza excepciones - los errores se loguean pero no son críticos.
  Future<void> _deleteLocalImages(List<String> localPaths) async {
    for (final path in localPaths) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
          // ignore: avoid_print
          print('[ItemProcessor] Imagen local eliminada: $path');
        }
      } catch (e) {
        // No es crítico, las imágenes huérfanas se limpiarán después
        // ignore: avoid_print
        print('[ItemProcessor] Error eliminando imagen local: $path - $e');
      }
    }
  }
}
