// lib/infra/sync/upload_queue_worker.dart
//
// Worker reactivo para procesar la cola de uploads.
// Características:
// - Se mantiene en modo sleep cuando la cola está vacía
// - Se despierta (wake) cuando se agrega un item a la cola
// - Reintentos con backoff exponencial
// - Lee SOLO del payload serializado (no del draftsBox)
// - Maneja race conditions entre main isolate y worker

import 'dart:async';
import 'dart:io';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/repositories/queue_repository.dart' as domain;
import '../logging/logger_port.dart';
import '../storage/adapters/adapters.dart';
import '../storage/hive_config.dart';
import '../storage/worker_supabase_client.dart';

/// Estados del worker.
enum WorkerState {
  idle,      // Esperando items
  running,   // Procesando
  stopping,  // Deteniendo
  stopped,   // Detenido
}

/// Servicio de upload que maneja la cola de reportes.
/// 
/// Diseñado para evitar race conditions:
/// - El payload se serializa ANTES de encolar (inmutable)
/// - El worker NO accede al draftsBox
/// - Usa locks de archivo para coordinar acceso entre isolates
class UploadQueueWorker {
  UploadQueueWorker({
    LoggerPort? logger,
    Duration? pollInterval,
    Duration? maxBackoff,
  })  : _logger = logger ?? const NullLogger(),
        _pollInterval = pollInterval ?? const Duration(seconds: 30),
        _maxBackoff = maxBackoff ?? const Duration(minutes: 15);

  final LoggerPort _logger;
  final Duration _pollInterval;
  final Duration _maxBackoff;

  WorkerState _state = WorkerState.stopped;
  Timer? _pollTimer;
  Completer<void>? _wakeCompleter;
  bool _isProcessing = false;

  WorkerState get state => _state;
  bool get isRunning => _state == WorkerState.running;
  bool get isIdle => _state == WorkerState.idle;

  // ══════════════════════════════════════════════════════════════════════════
  // LIFECYCLE
  // ══════════════════════════════════════════════════════════════════════════

  /// Inicia el worker. 
  /// Entra en modo idle esperando items o wake signals.
  Future<void> start() async {
    if (_state == WorkerState.running || _state == WorkerState.idle) {
      _logger.debug('Worker already running/idle');
      return;
    }

    _logger.info('Starting upload queue worker');
    _state = WorkerState.idle;
    _startPolling();
  }

  /// Detiene el worker gracefully.
  Future<void> stop() async {
    if (_state == WorkerState.stopped) return;

    _logger.info('Stopping upload queue worker');
    _state = WorkerState.stopping;
    _pollTimer?.cancel();
    
    // Esperar a que termine el procesamiento actual
    while (_isProcessing) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    
    _state = WorkerState.stopped;
    _logger.info('Worker stopped');
  }

  /// Despierta al worker para procesar items inmediatamente.
  /// Llamar cuando se agrega un nuevo item a la cola.
  void wake() {
    _logger.debug('Wake signal received');
    _wakeCompleter?.complete();
    _wakeCompleter = null;
    
    // Si está en idle, iniciar procesamiento inmediato
    if (_state == WorkerState.idle && !_isProcessing) {
      _processQueue();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // POLLING
  // ══════════════════════════════════════════════════════════════════════════

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      if (_state == WorkerState.idle && !_isProcessing) {
        _processQueue();
      }
    });
    
    // Procesar inmediatamente al iniciar
    _processQueue();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PROCESSING
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _processQueue() async {
    if (_isProcessing) return;
    if (_state != WorkerState.idle && _state != WorkerState.running) return;

    _isProcessing = true;
    _state = WorkerState.running;
    
    try {
      await _processAllPendingItems();
    } catch (e, st) {
      _logger.error('Error processing queue', ctx: {
        'error': e.toString(),
        'stackTrace': st.toString(),
      });
    } finally {
      _isProcessing = false;
      if (_state == WorkerState.running) {
        _state = WorkerState.idle;
      }
    }
  }

  Future<void> _processAllPendingItems() async {
    Box<QueueItemModel>? queueBox;
    
    try {
      // Abrir la box de queue (solo esta, no drafts)
      queueBox = await Hive.openBox<QueueItemModel>(HiveBoxes.queue);
      
      final pendingItems = queueBox.values
          .where((m) => m.status == QueueItemStatus.pending && m.isReady)
          .toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      
      if (pendingItems.isEmpty) {
        _logger.debug('No pending items to process');
        return;
      }

      _logger.info('Processing ${pendingItems.length} pending items');

      // Inicializar Supabase solo si hay items
      final supabase = await WorkerSupabaseClient.initialize();
      if (supabase == null) {
        _logger.warn('Could not authenticate - skipping upload');
        return;
      }

      final mappingsBox = await Hive.openBox<dynamic>('mappings');

      for (final model in pendingItems) {
        if (_state == WorkerState.stopping) break;
        
        await _processItem(model, queueBox, mappingsBox, supabase);
      }

      await mappingsBox.close();
    } finally {
      await queueBox?.close();
      await WorkerSupabaseClient.close();
    }
  }

  Future<void> _processItem(
    QueueItemModel model,
    Box<QueueItemModel> queueBox,
    Box<dynamic> mappingsBox,
    SupabaseClient supabase,
  ) async {
    final stopwatch = Stopwatch()..start();
    
    try {
      _logger.info('Processing item', ctx: {
        'id': model.id,
        'localId': model.localId,
        'retryCount': model.retryCount,
      });

      // Marcar como uploading
      final uploadingModel = model.copyWith(
        status: QueueItemStatus.uploading,
        lastAttemptAt: DateTime.now(),
      );
      await queueBox.put(model.id, uploadingModel);

      // Verificar que el payload existe
      if (model.payload.isEmpty) {
        _logger.error('Empty payload for item ${model.id}');
        await _markAsFailed(queueBox, model, 'Payload vacío');
        return;
      }

      // Deserializar payload
      final payload = domain.ReportUploadPayload.deserialize(model.payload);
      
      _logger.debug('Payload loaded', ctx: {
        'localId': payload.localId,
        'mediciones': payload.mediciones.length,
        'tareas': payload.tareas.length,
        'productos': payload.productos.length,
        'fotos': payload.fotosPaths.length,
      });

      // 1. Subir imágenes primero
      final uploadedImageUrls = await _uploadImages(payload, supabase);

      // 2. Subir reporte via RPC
      final rpcPayload = _buildRpcPayload(payload, uploadedImageUrls);
      
      final result = await supabase
          .schema('pileteria')
          .rpc('submit_reporte', params: rpcPayload);

      final response = result as Map<String, dynamic>;
      
      if (response['success'] != true) {
        throw Exception('RPC returned success=false: $response');
      }

      final remoteId = response['reporte_id'] as int;
      final alreadyExists = response['already_exists'] as bool? ?? false;

      // 3. Guardar mapeo y marcar como completado
      await mappingsBox.put('report_${model.localId}', remoteId.toString());
      
      final completedModel = model.copyWith(
        status: QueueItemStatus.completed,
        remoteId: remoteId.toString(),
        lastAttemptAt: DateTime.now(),
      );
      await queueBox.put(model.id, completedModel);

      stopwatch.stop();
      _logger.info('Item processed successfully', ctx: {
        'id': model.id,
        'remoteId': remoteId,
        'alreadyExists': alreadyExists,
        'durationMs': stopwatch.elapsedMilliseconds,
      });
      
    } on SocketException catch (e) {
      // Error de red - reintentar indefinidamente
      await _handleTransientError(queueBox, model, e.toString());
    } on TimeoutException catch (e) {
      // Timeout - reintentar indefinidamente
      await _handleTransientError(queueBox, model, e.toString());
    } on PostgrestException catch (e) {
      if (e.code == '409' || e.message.contains('already exists')) {
        // Idempotencia: tratar como éxito
        _logger.info('Report already exists (idempotent)', ctx: {'id': model.id});
        final completedModel = model.copyWith(
          status: QueueItemStatus.completed,
          lastAttemptAt: DateTime.now(),
        );
        await queueBox.put(model.id, completedModel);
      } else if (e.code == '401') {
        // Auth error - intentar refresh y reintentar
        await _handleAuthError(queueBox, model, e.toString());
      } else if (_isPermanentError(e.code)) {
        // Error permanente - no reintentar
        await _markAsFailed(queueBox, model, e.toString());
      } else {
        // Otro error de servidor - reintentar
        await _handleTransientError(queueBox, model, e.toString());
      }
    } catch (e) {
      // Error desconocido - reintentar con límite
      await _handleUnknownError(queueBox, model, e.toString());
    }
  }

  bool _isPermanentError(String? code) {
    return code == '400' || // Bad request
           code == '404' || // Not found
           code == '422';   // Validation error
  }

  Future<List<String>> _uploadImages(
    domain.ReportUploadPayload payload,
    SupabaseClient supabase,
  ) async {
    final uploadedUrls = <String>[];
    
    for (var i = 0; i < payload.fotosPaths.length; i++) {
      final localPath = payload.fotosPaths[i];
      final file = File(localPath);
      
      if (!file.existsSync()) {
        _logger.warn('Image file not found: $localPath');
        continue;
      }

      try {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final extension = localPath.split('.').last.toLowerCase();
        final remotePath = 'reportes/${payload.localId}/${timestamp}_$i.$extension';

        await supabase.storage.from('reportes').upload(remotePath, file);
        final publicUrl = supabase.storage.from('reportes').getPublicUrl(remotePath);
        uploadedUrls.add(publicUrl);
        
        _logger.debug('Image uploaded', ctx: {'path': remotePath});
      } catch (e) {
        _logger.error('Error uploading image', ctx: {
          'path': localPath,
          'error': e.toString(),
        });
        // No abortar - continuar sin la imagen
      }
    }
    
    return uploadedUrls;
  }

  Map<String, dynamic> _buildRpcPayload(
    domain.ReportUploadPayload payload,
    List<String> imageUrls,
  ) {
    final medicionesArray = payload.mediciones.map((m) => {
      'medicion_tipo_id': m.medicionTipoId,
      'valor_decimal': m.valorNumerico,
      'valor_entero': null,
      'valor_enum': m.valorEnum,
    }).toList();

    final tareasArray = payload.tareas.map((t) => {
      'tarea_id': int.tryParse(t.tareaId) ?? 0,
      'observacion': t.observacion,
    }).toList();

    final itemsArray = payload.productos.map((p) => {
      'item_id': int.tryParse(p.productoId) ?? 0,
      'cantidad': p.cantidad,
      'precio_unitario': null,
      'marca_snapshot': null,
    }).toList();

    final imagenesArray = imageUrls.map((url) => {'url': url}).toList();

    return {
      'p_piscina_id': int.tryParse(payload.piscinaId) ?? 0,
      'p_client_local_id': payload.localId,
      'p_estado': 'enviado',
      'p_observaciones': payload.observacionGeneral,
      'p_realizado_en': payload.fechaVisita.toIso8601String(),
      'p_mediciones': medicionesArray,
      'p_tareas': tareasArray,
      'p_items': itemsArray,
      'p_imagenes': imagenesArray,
    };
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ERROR HANDLING
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _handleTransientError(
    Box<QueueItemModel> queueBox,
    QueueItemModel model,
    String errorMessage,
  ) async {
    // Errores de red/servidor: reintentar indefinidamente con backoff
    final nextRetry = _calculateNextRetry(model.retryCount);
    final updatedModel = model.copyWith(
      status: QueueItemStatus.retrying,
      retryCount: model.retryCount + 1,
      nextRetryAt: nextRetry,
      lastAttemptAt: DateTime.now(),
      errorMessage: errorMessage,
    );
    await queueBox.put(model.id, updatedModel);
    
    _logger.warn('Transient error, will retry', ctx: {
      'id': model.id,
      'retryCount': updatedModel.retryCount,
      'nextRetry': nextRetry.toIso8601String(),
      'error': errorMessage,
    });
  }

  Future<void> _handleAuthError(
    Box<QueueItemModel> queueBox,
    QueueItemModel model,
    String errorMessage,
  ) async {
    // Intentar refresh de sesión
    try {
      final refreshed = await WorkerSupabaseClient.refreshSession();
      if (refreshed) {
        // Sesión refrescada - reintentar inmediatamente
        final updatedModel = model.copyWith(
          status: QueueItemStatus.pending,
          lastAttemptAt: DateTime.now(),
        );
        await queueBox.put(model.id, updatedModel);
        return;
      }
    } catch (_) {}
    
    // No se pudo refrescar - marcar para reintento
    await _handleTransientError(queueBox, model, 'Auth failed: $errorMessage');
  }

  Future<void> _handleUnknownError(
    Box<QueueItemModel> queueBox,
    QueueItemModel model,
    String errorMessage,
  ) async {
    // Errores desconocidos: reintentar con límite
    if (model.retryCount >= model.maxRetries) {
      await _markAsFailed(queueBox, model, errorMessage);
    } else {
      await _handleTransientError(queueBox, model, errorMessage);
    }
  }

  Future<void> _markAsFailed(
    Box<QueueItemModel> queueBox,
    QueueItemModel model,
    String errorMessage,
  ) async {
    final failedModel = model.copyWith(
      status: QueueItemStatus.failed,
      lastAttemptAt: DateTime.now(),
      errorMessage: errorMessage,
    );
    await queueBox.put(model.id, failedModel);
    
    _logger.error('Item marked as failed (permanent)', ctx: {
      'id': model.id,
      'error': errorMessage,
    });
  }

  DateTime _calculateNextRetry(int retryCount) {
    // Backoff exponencial: 30s, 60s, 120s, 240s, ... hasta max
    const baseSeconds = 30;
    final multiplier = 1 << retryCount; // 2^retryCount
    final delaySeconds = baseSeconds * multiplier;
    final cappedDelay = Duration(
      seconds: delaySeconds.clamp(0, _maxBackoff.inSeconds),
    );
    
    // Agregar jitter ±10%
    final jitterMs = (cappedDelay.inMilliseconds * 0.1 * (2 * (0.5 - _random()) + 1)).toInt();
    
    return DateTime.now().add(cappedDelay + Duration(milliseconds: jitterMs));
  }

  double _random() {
    // Simple pseudo-random para jitter
    return DateTime.now().microsecondsSinceEpoch % 1000 / 1000;
  }
}
