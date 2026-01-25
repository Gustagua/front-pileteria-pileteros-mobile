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
import 'worker_state.dart';

/// Procesa items individuales de la cola.
class ItemProcessor {
  ItemProcessor({
    required this.supabase,
  });

  final SupabaseClient supabase;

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
      final imageUrls = await _uploadImages(payload);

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
  // UPLOAD IMAGES
  // ══════════════════════════════════════════════════════════════════════════

  /// Sube imágenes a Storage. Lanza excepción si hay error de conexión.
  ///
  /// Errores de conexión (SocketException, Timeout) se propagan para
  /// que el item se reintente completo. Otros errores (archivo no existe,
  /// error de Storage) se ignoran y la imagen se omite.
  Future<List<String>> _uploadImages(domain.ReportUploadPayload payload) async {
    final urls = <String>[];

    for (var i = 0; i < payload.fotosPaths.length; i++) {
      final localPath = payload.fotosPaths[i];
      final file = File(localPath);

      if (!file.existsSync()) {
        // ignore: avoid_print
        print('[ItemProcessor] Imagen no existe, omitiendo: $localPath');
        continue;
      }

      try {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final ext = localPath.split('.').last.toLowerCase();
        final remotePath = 'reportes/${payload.localId}/${timestamp}_$i.$ext';

        await supabase.storage.from('reportes').upload(remotePath, file);
        final url = supabase.storage.from('reportes').getPublicUrl(remotePath);
        urls.add(url);
      } on SocketException {
        // Error de conexión: propagar para reintentar todo el item
        rethrow;
      } on TimeoutException {
        // Timeout: propagar para reintentar todo el item
        rethrow;
      } catch (e) {
        // Otros errores (Storage, permisos, etc): omitir imagen
        // ignore: avoid_print
        print('[ItemProcessor] Error subiendo imagen (no es conexión): $e');
      }
    }

    return urls;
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
}
