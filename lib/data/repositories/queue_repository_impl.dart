import 'dart:async';
import 'dart:io';

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/core/result.dart';
import '../../domain/core/retry_policy.dart';
import '../../domain/repositories/image_upload_repository.dart';
import '../../domain/repositories/queue_repository.dart';
import '../../infra/logging/logger_port.dart';
import '../../infra/storage/adapters/report_draft_model.dart';
import '../../infra/sync/sync_events.dart';
import '../../infra/sync/sync_state_bus.dart';
import '../datasources/queue_datasource.dart';
import '../datasources/report_datasource.dart';

/// Implementación de QueueRepository.
class QueueRepositoryImpl implements QueueRepository {
  QueueRepositoryImpl({
    required QueueLocalDataSource queueDataSource,
    required ReportRemoteDataSource reportRemoteDataSource,
    required ReportLocalDataSource reportLocalDataSource,
    required ImageUploadRepository imageUploadRepository,
    required Box<ReportDraftModel> draftsBox,
    LoggerPort? logger,
    UploadRetryPolicy? retryPolicy,
  })  : _queueDataSource = queueDataSource,
        _reportRemoteDataSource = reportRemoteDataSource,
        _reportLocalDataSource = reportLocalDataSource,
        _imageUploadRepository = imageUploadRepository,
        _draftsBox = draftsBox,
        _logger = logger ?? const NullLogger(),
        _retryPolicy = retryPolicy ?? const UploadRetryPolicy();

  final QueueLocalDataSource _queueDataSource;
  final ReportRemoteDataSource _reportRemoteDataSource;
  final ReportLocalDataSource _reportLocalDataSource;
  final ImageUploadRepository _imageUploadRepository;
  final Box<ReportDraftModel> _draftsBox;
  final LoggerPort _logger;
  final UploadRetryPolicy _retryPolicy;

  /// Controllers para streams reactivos.
  final _queueController = StreamController<List<QueueItem>>.broadcast();
  final _completedController = StreamController<QueueItem>.broadcast();

  /// Máximo de reintentos para errores que SÍ tienen límite (errores desconocidos).
  /// NOTA: Errores de red/servidor NO tienen límite (reintentan indefinidamente).
  static const int maxRetriesForUnknownErrors = 10;

  @override
  Future<Result<List<QueueItem>, Failure>> getQueueItems() async {
    try {
      final items = await _queueDataSource.getAllItems();
      return Result.success(items);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<QueueItem>, Failure>> getPendingItems() async {
    try {
      final items = await _queueDataSource.getItemsByStatus(
        QueueItemStatus.pending,
      );
      return Result.success(items);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(
    String reporteId,
  ) async {
    try {
      final item = await _queueDataSource.getQueueItemByReporte(reporteId);
      return Result.success(item);
    } catch (e) {
      // No encontrado no es error
      return const Result.success(null);
    }
  }

  @override
  Future<Result<Map<QueueItemStatus, int>, Failure>> getQueueStats() async {
    try {
      final stats = await _queueDataSource.countByStatus();
      return Result.success(stats);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<QueueItem, Failure>> enqueue(String reporteId) async {
    try {
      // Verificar si ya está en cola
      try {
        final existing = await _queueDataSource.getQueueItemByReporte(reporteId);
        if (existing != null) {
          return Result.success(existing);
        }
      } catch (_) {
        // No existe, continuar
      }

      // IMPORTANTE: Forzar lectura fresca desde disco
      // Hive puede tener una referencia cached al objeto viejo sin las mediciones
      // Hacemos compact() para forzar escritura y luego leemos
      await _draftsBox.flush();
      
      // Leer el draft y serializar al payload
      final draft = _draftsBox.get(reporteId);
      if (draft == null) {
        return Result.failure(
          NotFoundFailure(message: 'Draft no encontrado: $reporteId'),
        );
      }

      // DEBUG: Log para verificar qué hay en el draft
      // ignore: avoid_print
      print('[QueueRepo] enqueue: draft leído key=$reporteId');
      // ignore: avoid_print
      print('[QueueRepo] enqueue: draft.mediciones.length=${draft.mediciones.length}');
      // ignore: avoid_print
      print('[QueueRepo] enqueue: draft.tareas.length=${draft.tareas.length}');

      // Serializar draft a payload JSON
      final payload = _serializeDraftToPayload(draft);
      
      _logger.info('Enqueuing report with payload', ctx: {
        'reporteId': reporteId,
        'mediciones': draft.mediciones.length,
        'tareas': draft.tareas.length,
        'productos': draft.productos.length,
        'fotos': draft.fotosPaths.length,
      });

      final item = QueueItem(
        id: 'queue_${DateTime.now().millisecondsSinceEpoch}',
        reporteId: reporteId,
        payload: payload.serialize(),
        status: QueueItemStatus.pending,
        createdAt: DateTime.now(),
      );

      await _queueDataSource.saveQueueItem(item);
      return Result.success(item);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  /// Serializa un draft a ReportUploadPayload.
  ReportUploadPayload _serializeDraftToPayload(ReportDraftModel draft) {
    return ReportUploadPayload(
      localId: draft.localId,
      piscinaId: draft.piscinaId,
      cuentaId: draft.cuentaId,
      fechaVisita: draft.fechaVisita,
      mediciones: draft.mediciones.map((m) => PayloadMedicion(
        medicionTipoId: m.medicionTipoId,
        valorNumerico: m.valorNumerico,
        valorEnum: m.valorEnum,
        observacion: m.observacion,
      )).toList(),
      tareas: draft.tareas.map((t) => PayloadTarea(
        tareaId: t.tareaId,
        completada: t.completada,
        observacion: t.observacion,
      )).toList(),
      productos: draft.productos.map((p) => PayloadProducto(
        productoId: p.productoId,
        cantidad: p.cantidad,
        unidadMedidaId: p.unidadMedidaId,
        observacion: p.observacion,
      )).toList(),
      fotosPaths: draft.fotosPaths,
      observacionGeneral: draft.observacionGeneral,
      estadoPiscina: draft.estadoPiscina,
    );
  }

  @override
  Future<Result<bool, Failure>> processNext() async {
    try {
      final next = await _queueDataSource.getNextPending();
      if (next == null) {
        return const Result.success(false);
      }

      return _processItem(next);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<int, Failure>> processAll() async {
    try {
      var successCount = 0;
      var processedIds = <String>{};

      // Obtener todos los items pending una sola vez
      final pendingItems = await _queueDataSource.getItemsByStatus(
        QueueItemStatus.pending,
      );
      
      _logger.info('Processing queue', ctx: {
        'pending_count': pendingItems.length,
      });
      
      if (pendingItems.isEmpty) {
        _logger.debug('Queue is empty, nothing to process');
        return const Result.success(0);
      }

      // Ordenar por fecha de creación (FIFO)
      pendingItems.sort((a, b) => a.createdAt.compareTo(b.createdAt));

      for (final item in pendingItems) {
        // Evitar procesar el mismo item dos veces
        if (processedIds.contains(item.id)) continue;
        processedIds.add(item.id);

        // Verificar si debe esperar por backoff
        if (_shouldWaitForBackoff(item)) {
          _logger.debug('Skipping item due to backoff', ctx: {
            'item_id': item.id,
            'reporte_id': item.reporteId,
            'attempt_count': item.attemptCount,
          });
          continue;
        }

        _logger.info('Processing queue item', ctx: {
          'item_id': item.id,
          'reporte_id': item.reporteId,
          'attempt_count': item.attemptCount,
        });

        final result = await _processItem(item);
        if (result.isSuccess && result.value == true) {
          successCount++;
          _logger.info('Queue item processed successfully', ctx: {
            'item_id': item.id,
            'reporte_id': item.reporteId,
          });
        } else if (result.isFailure) {
          _logger.warn('Queue item failed', ctx: {
            'item_id': item.id,
            'reporte_id': item.reporteId,
            'error': result.error.message,
          });
        }
      }

      _logger.info('Queue processing completed', ctx: {
        'success_count': successCount,
        'total_processed': processedIds.length,
      });

      return Result.success(successCount);
    } catch (e, st) {
      _logger.error('Queue processing failed', exception: e, stackTrace: st);
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> retry(String queueItemId) async {
    try {
      final item = await _queueDataSource.getQueueItemById(queueItemId);
      if (item == null) {
        return const Result.failure(
            NotFoundFailure(message: 'Item no encontrado'));
      }

      // Reset del contador de intentos
      await _queueDataSource.updateStatus(
        queueItemId,
        QueueItemStatus.pending,
      );

      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> cancel(String queueItemId) async {
    try {
      await _queueDataSource.deleteQueueItem(queueItemId);
      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<int, Failure>> clearCompleted() async {
    try {
      final count = await _queueDataSource.deleteCompleted();
      return Result.success(count);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ══════════════════════════════════════════════════════════════════════════

  Future<Result<bool, Failure>> _processItem(QueueItem item) async {
    final stopwatch = Stopwatch()..start();
    
    try {
      _logger.debug('Starting item processing', ctx: {
        'item_id': item.id,
        'reporte_id': item.reporteId,
        'attempt': item.attemptCount + 1,
      });
      
      // Marcar como uploading y emitir evento
      await _queueDataSource.updateStatus(item.id, QueueItemStatus.uploading);
      SyncStateBus().emit(ItemStarted(item.reporteId));

      // Obtener el reporte local
      final reporte = await _reportLocalDataSource.getReporteById(item.reporteId);
      if (reporte == null) {
        _logger.warn('Report not found, removing from queue', ctx: {
          'item_id': item.id,
          'reporte_id': item.reporteId,
        });
        // Si el reporte no existe, eliminar de cola
        await _queueDataSource.deleteQueueItem(item.id);
        return const Result.success(false);
      }
      
      // ═══════════════════════════════════════════════════════════════════════
      // PASO 1: Subir TODAS las imágenes primero (pseudo-transaccional)
      // Si falla cualquier imagen, NO subimos el reporte.
      // ═══════════════════════════════════════════════════════════════════════
      final localImagenes = await _reportLocalDataSource.getReporteImagenes(item.reporteId);
      final totalImages = localImagenes.length;
      _logger.debug('Found local images', ctx: {
        'count': totalImages,
        'reporte_id': item.reporteId,
      });
      
      final uploadedUrls = <String>[];
      for (var i = 0; i < localImagenes.length; i++) {
        final imagen = localImagenes[i];
        _logger.debug('Uploading image', ctx: {
          'index': i + 1,
          'total': totalImages,
          'reporte_id': item.reporteId,
        });
        
        // Emitir progreso
        SyncStateBus().emit(ItemProgress(item.reporteId, i, totalImages));
        
        final uploadResult = await _imageUploadRepository.uploadImage(
          localPath: imagen.url,
          reportId: item.reporteId,
          index: i,
        );
        
        // Si falla una imagen, abortar TODO el upload del reporte
        if (uploadResult.isFailure) {
          final failure = uploadResult.error;
          _logger.warn('Image upload failed, aborting report upload', ctx: {
            'index': i,
            'error': failure.message,
            'reporte_id': item.reporteId,
            'is_transient': failure.isTransient,
          });
          
          return await _handleFailure(item, failure, stopwatch);
        }
        
        final uploadedUrl = uploadResult.value.remoteUrl;
        uploadedUrls.add(uploadedUrl);
        
        // Emitir progreso (imagen subida)
        SyncStateBus().emit(ItemProgress(item.reporteId, i + 1, totalImages));
        
        _logger.debug('Image uploaded', ctx: {
          'index': i + 1,
          'url': uploadedUrl,
        });
      }

      // ═══════════════════════════════════════════════════════════════════════
      // PASO 2: Subir el reporte y tablas relacionadas (transacción en servidor)
      // Solo llegamos aquí si TODAS las imágenes se subieron exitosamente.
      // ═══════════════════════════════════════════════════════════════════════
      _logger.debug('Uploading report to server', ctx: {
        'reporte_id': item.reporteId,
        'images_uploaded': uploadedUrls.length,
      });

      // Intentar subir reporte
      final serverReporte = await _reportRemoteDataSource.uploadReporte(
        reporte,
        item.reporteId,
      );

      // ═══════════════════════════════════════════════════════════════════════
      // ÉXITO: Guardar mapeo y marcar completado
      // ═══════════════════════════════════════════════════════════════════════
      await _reportLocalDataSource.saveIdMapping(
        item.reporteId,
        serverReporte.id.toString(),
      );

      await _queueDataSource.updateStatus(item.id, QueueItemStatus.completed);
      
      // Notificar completado
      final completedItem = QueueItem(
        id: item.id,
        reporteId: item.reporteId,
        status: QueueItemStatus.completed,
        createdAt: item.createdAt,
        lastAttemptAt: DateTime.now(),
        attemptCount: item.attemptCount,
      );
      _completedController.add(completedItem);
      
      // Emitir evento al bus
      SyncStateBus().emit(ItemSucceeded(item.reporteId, remoteId: serverReporte.id));
      
      await _notifyQueueChanged();

      stopwatch.stop();
      _logger.info('Report uploaded successfully', ctx: {
        'item_id': item.id,
        'reporte_id': item.reporteId,
        'server_id': serverReporte.id,
        'duration_ms': stopwatch.elapsedMilliseconds,
        'images_count': uploadedUrls.length,
      });

      return const Result.success(true);
    } catch (e, st) {
      // Clasificar el error y decidir qué hacer
      final failure = _classifyException(e, st);
      return await _handleFailure(item, failure, stopwatch);
    }
  }

  /// Clasifica una excepción en el Failure apropiado.
  Failure _classifyException(Object error, StackTrace st) {
    _logger.debug('Classifying exception', ctx: {
      'type': error.runtimeType.toString(),
      'message': error.toString(),
    });

    // 1. Errores de red (sin conexión, timeout)
    if (error is SocketException) {
      return NetworkFailure(
        message: 'Sin conexión a internet',
        details: error,
      );
    }
    
    if (error is TimeoutException) {
      return NetworkFailure(
        message: 'Tiempo de espera agotado',
        isTimeout: true,
        details: error,
      );
    }

    // 2. Errores de Supabase (incluye HTTP status codes)
    if (error is PostgrestException) {
      final code = error.code;
      final message = error.message;
      
      // 409 Conflict (PGRST116 = unique violation en PostgREST)
      if (code == 'PGRST116' || code == '23505' || message.contains('duplicate') || message.contains('already exists')) {
        return ConflictFailure(
          message: 'El reporte ya existe en el servidor',
          details: error,
        );
      }
      
      // 401/403 Auth errors
      if (code == 'PGRST301' || code == '42501') {
        return AuthFailure(
          message: 'Error de autenticación: $message',
          isExpiredToken: true,
          details: error,
        );
      }
      
      // Otros errores de Postgres (generalmente 500)
      return ServerFailure(
        message: 'Error del servidor: $message',
        statusCode: 500,
        details: error,
      );
    }
    
    if (error is AuthException) {
      final message = error.message.toLowerCase();
      final isExpired = message.contains('expired') || 
                        message.contains('invalid') ||
                        message.contains('refresh');
      return AuthFailure(
        message: error.message,
        isExpiredToken: isExpired,
        details: error,
      );
    }
    
    if (error is StorageException) {
      final statusCodeStr = error.statusCode;
      final statusCode = statusCodeStr != null ? int.tryParse(statusCodeStr) : null;
      
      if (statusCode != null) {
        // Storage devuelve HTTP status codes reales
        if (statusCode == 409) {
          return ConflictFailure(
            message: 'El archivo ya existe',
            details: error,
          );
        }
        if (statusCode >= 500) {
          return ServerFailure(
            message: 'Error de almacenamiento (R2)',
            statusCode: statusCode,
            details: error,
          );
        }
        if (statusCode == 401 || statusCode == 403) {
          return AuthFailure(
            message: 'Sin permisos para subir archivos',
            details: error,
          );
        }
      }
      // Por defecto, errores de storage son transitorios (R2 caído)
      return ServerFailure(
        message: 'Error de almacenamiento: ${error.message}',
        statusCode: statusCode ?? 500,
        details: error,
      );
    }

    // 3. Errores HTTP genéricos
    if (error.toString().contains('SocketException') ||
        error.toString().contains('Connection refused') ||
        error.toString().contains('Network is unreachable') ||
        error.toString().contains('No address associated')) {
      return NetworkFailure(
        message: 'Error de conexión',
        details: error,
      );
    }

    // 4. Error desconocido - marcar como transitorio por seguridad
    _logger.warn('Unknown error type, treating as transient', ctx: {
      'type': error.runtimeType.toString(),
      'message': error.toString(),
      'stack': st.toString().split('\n').take(5).join('\n'),
    });
    
    return UnexpectedFailure(
      message: error.toString(),
      details: {'error': error, 'stackTrace': st},
    );
  }

  /// Maneja un failure aplicando la política de reintentos.
  Future<Result<bool, Failure>> _handleFailure(
    QueueItem item,
    Failure failure,
    Stopwatch stopwatch,
  ) async {
    stopwatch.stop();
    
    // Incrementar contador de intentos
    await _queueDataSource.incrementAttemptCount(item.id);
    final newAttemptCount = item.attemptCount + 1;

    // Consultar la política de reintentos
    final decision = _retryPolicy.decide(newAttemptCount, failure);
    
    _logger.debug('Retry decision', ctx: {
      'item_id': item.id,
      'attempt': newAttemptCount,
      'failure_type': failure.runtimeType.toString(),
      'is_transient': failure.isTransient,
      'decision': decision.runtimeType.toString(),
    });

    return switch (decision) {
      TreatAsSuccess(existingId: final existingId) => 
        await _handleConflictAsSuccess(item, existingId, stopwatch),
      
      AbortRetry(reason: final reason) =>
        await _handlePermanentFailure(item, failure, reason, stopwatch),
      
      RefreshSession() =>
        await _handleSessionRefresh(item, failure, stopwatch),
      
      RetryUntilConnected(delay: final delay) =>
        await _handleTransientFailure(item, failure, delay, isIndefinite: true, stopwatch: stopwatch),
      
      RetryAfter(delay: final delay) =>
        await _handleTransientFailure(item, failure, delay, isIndefinite: false, stopwatch: stopwatch),
    };
  }

  /// Maneja un 409 Conflict como éxito (idempotencia).
  Future<Result<bool, Failure>> _handleConflictAsSuccess(
    QueueItem item,
    String? existingId,
    Stopwatch stopwatch,
  ) async {
    _logger.info('Report already exists (409), treating as success', ctx: {
      'item_id': item.id,
      'reporte_id': item.reporteId,
      'existing_server_id': existingId,
      'duration_ms': stopwatch.elapsedMilliseconds,
    });

    // Si tenemos el ID del servidor existente, guardarlo
    if (existingId != null) {
      await _reportLocalDataSource.saveIdMapping(item.reporteId, existingId);
    }

    await _queueDataSource.updateStatus(item.id, QueueItemStatus.completed);
    
    final completedItem = QueueItem(
      id: item.id,
      reporteId: item.reporteId,
      status: QueueItemStatus.completed,
      createdAt: item.createdAt,
      lastAttemptAt: DateTime.now(),
      attemptCount: item.attemptCount,
    );
    _completedController.add(completedItem);
    await _notifyQueueChanged();

    return const Result.success(true);
  }

  /// Maneja un error permanente (no reintentar).
  Future<Result<bool, Failure>> _handlePermanentFailure(
    QueueItem item,
    Failure failure,
    String reason,
    Stopwatch stopwatch,
  ) async {
    _logger.error('Permanent failure, aborting', ctx: {
      'item_id': item.id,
      'reporte_id': item.reporteId,
      'reason': reason,
      'failure': failure.message,
      'duration_ms': stopwatch.elapsedMilliseconds,
    });

    await _queueDataSource.updateStatus(
      item.id,
      QueueItemStatus.failed,
      errorMessage: reason,
    );
    
    // Emitir evento de fallo definitivo
    SyncStateBus().emit(ItemFailed(item.reporteId, reason, isDefinitive: true));
    
    await _notifyQueueChanged();

    return Result.failure(failure);
  }

  /// Maneja un error transitorio (reintentar después de backoff).
  Future<Result<bool, Failure>> _handleTransientFailure(
    QueueItem item,
    Failure failure,
    Duration delay, {
    required bool isIndefinite,
    required Stopwatch stopwatch,
  }) async {
    final newAttemptCount = item.attemptCount + 1;
    
    // Para errores transitorios con límite, verificar si excedimos
    if (!isIndefinite && newAttemptCount >= maxRetriesForUnknownErrors) {
      return _handlePermanentFailure(
        item,
        failure,
        'Máximo de reintentos alcanzado ($maxRetriesForUnknownErrors)',
        stopwatch,
      );
    }

    _logger.warn('Transient failure, will retry', ctx: {
      'item_id': item.id,
      'reporte_id': item.reporteId,
      'attempt': newAttemptCount,
      'retry_in_seconds': delay.inSeconds,
      'is_indefinite': isIndefinite,
      'failure': failure.message,
      'duration_ms': stopwatch.elapsedMilliseconds,
    });

    await _queueDataSource.updateStatus(
      item.id,
      QueueItemStatus.pending,
      errorMessage: 'Reintentando en ${delay.inSeconds}s: ${failure.message}',
    );
    
    // Emitir evento de reintento programado
    final nextAttempt = DateTime.now().add(delay);
    SyncStateBus().emit(ItemRetryScheduled(item.reporteId, nextAttempt, isTransient: true));
    
    await _notifyQueueChanged();

    return const Result.success(false);
  }

  /// Maneja un error de sesión expirada intentando refresh.
  Future<Result<bool, Failure>> _handleSessionRefresh(
    QueueItem item,
    Failure failure,
    Stopwatch stopwatch,
  ) async {
    _logger.info('Session expired, attempting refresh', ctx: {
      'item_id': item.id,
      'reporte_id': item.reporteId,
    });

    try {
      // Intentar refresh de sesión
      final supabase = Supabase.instance.client;
      await supabase.auth.refreshSession();
      
      _logger.info('Session refreshed successfully', ctx: {
        'item_id': item.id,
      });
      
      // Dejar en pending para reintentar inmediatamente
      await _queueDataSource.updateStatus(
        item.id,
        QueueItemStatus.pending,
        errorMessage: 'Sesión renovada, reintentando...',
      );
      await _notifyQueueChanged();
      
      return const Result.success(false);
    } catch (refreshError) {
      _logger.error('Session refresh failed', ctx: {
        'item_id': item.id,
        'error': refreshError.toString(),
      });
      
      // Si falla el refresh, tratar como error transitorio
      return _handleTransientFailure(
        item,
        const AuthFailure(message: 'No se pudo renovar la sesión'),
        const Duration(seconds: 60),
        isIndefinite: true,
        stopwatch: stopwatch,
      );
    }
  }

  /// Verifica si el item debe esperar por backoff antes de reintentar.
  bool _shouldWaitForBackoff(QueueItem item) {
    if (item.lastAttemptAt == null || item.attemptCount == 0) {
      return false;
    }

    // Usar la política de reintentos para calcular el delay con jitter
    final delay = _retryPolicy.calculateDelayWithJitter(item.attemptCount - 1);
    final nextAttempt = item.lastAttemptAt!.add(delay);
    final shouldWait = DateTime.now().isBefore(nextAttempt);
    
    if (shouldWait) {
      _logger.debug('Backoff active', ctx: {
        'item_id': item.id,
        'attempt': item.attemptCount,
        'delay_seconds': delay.inSeconds,
        'next_attempt': nextAttempt.toIso8601String(),
      });
    }
    
    return shouldWait;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // STREAMS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Stream<List<QueueItem>> watchQueue() => _queueController.stream;

  @override
  Stream<QueueItem> watchCompleted() => _completedController.stream;

  /// Notifica cambios en la cola.
  Future<void> _notifyQueueChanged() async {
    final items = await _queueDataSource.getAllItems();
    _queueController.add(items);
  }
}
