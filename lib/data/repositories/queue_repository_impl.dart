import 'dart:async';

import '../../domain/core/result.dart';
import '../../domain/repositories/image_upload_repository.dart';
import '../../domain/repositories/queue_repository.dart';
import '../datasources/queue_datasource.dart';
import '../datasources/report_datasource.dart';

/// Implementación de QueueRepository.
class QueueRepositoryImpl implements QueueRepository {
  QueueRepositoryImpl({
    required QueueLocalDataSource queueDataSource,
    required ReportRemoteDataSource reportRemoteDataSource,
    required ReportLocalDataSource reportLocalDataSource,
    required ImageUploadRepository imageUploadRepository,
  })  : _queueDataSource = queueDataSource,
        _reportRemoteDataSource = reportRemoteDataSource,
        _reportLocalDataSource = reportLocalDataSource,
        _imageUploadRepository = imageUploadRepository;

  final QueueLocalDataSource _queueDataSource;
  final ReportRemoteDataSource _reportRemoteDataSource;
  final ReportLocalDataSource _reportLocalDataSource;
  final ImageUploadRepository _imageUploadRepository;

  /// Controllers para streams reactivos.
  final _queueController = StreamController<List<QueueItem>>.broadcast();
  final _completedController = StreamController<QueueItem>.broadcast();

  /// Máximo de reintentos antes de marcar como fallido permanente.
  static const int maxRetries = 5;

  /// Base del backoff exponencial (en segundos).
  static const int backoffBaseSeconds = 30;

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

      final item = QueueItem(
        id: 'queue_${DateTime.now().millisecondsSinceEpoch}',
        reporteId: reporteId,
        status: QueueItemStatus.pending,
        createdAt: DateTime.now(),
      );

      await _queueDataSource.saveQueueItem(item);
      return Result.success(item);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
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

      while (true) {
        final next = await _queueDataSource.getNextPending();
        if (next == null) break;

        // Verificar si debe esperar por backoff
        if (_shouldWaitForBackoff(next)) {
          continue;
        }

        final result = await _processItem(next);
        if (result.isSuccess && result.value == true) {
          successCount++;
        }
      }

      return Result.success(successCount);
    } catch (e) {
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
    try {
      // Marcar como uploading
      await _queueDataSource.updateStatus(item.id, QueueItemStatus.uploading);

      // Obtener el reporte local
      final reporte = await _reportLocalDataSource.getReporteById(item.reporteId);
      if (reporte == null) {
        // Si el reporte no existe, eliminar de cola
        await _queueDataSource.deleteQueueItem(item.id);
        return const Result.success(false);
      }
      
      // Obtener imágenes locales del reporte
      final localImagenes = await _reportLocalDataSource.getReporteImagenes(item.reporteId);
      
      // Subir imágenes primero (si hay) usando ImageUploadRepository
      final uploadedUrls = <String>[];
      for (var i = 0; i < localImagenes.length; i++) {
        final imagen = localImagenes[i];
        // imagen.url aquí es el path local
        final uploadResult = await _imageUploadRepository.uploadImage(
          localPath: imagen.url,
          reportId: item.reporteId,
          index: i,
        );
        
        uploadResult.when(
          success: (result) => uploadedUrls.add(result.remoteUrl),
          failure: (_) {
            // Log error pero continuar con otras imágenes
            // Si falla una imagen, no abortar todo el reporte
          },
        );
      }

      // Intentar subir reporte
      final serverReporte = await _reportRemoteDataSource.uploadReporte(
        reporte,
        item.reporteId,
      );

      // Guardar mapeo de IDs
      await _reportLocalDataSource.saveIdMapping(
        item.reporteId,
        serverReporte.id.toString(),
      );

      // Marcar como completado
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
      await _notifyQueueChanged();

      // Actualizar reporte local con ID del servidor
      // (opcional: se puede eliminar el local)

      return const Result.success(true);
    } catch (e) {
      // Incrementar contador de intentos
      await _queueDataSource.incrementAttemptCount(item.id);

      final newAttemptCount = item.attemptCount + 1;
      final newStatus = newAttemptCount >= maxRetries
          ? QueueItemStatus.failed
          : QueueItemStatus.pending;

      await _queueDataSource.updateStatus(
        item.id,
        newStatus,
        errorMessage: e.toString(),
      );

      return const Result.success(false);
    }
  }

  bool _shouldWaitForBackoff(QueueItem item) {
    if (item.lastAttemptAt == null || item.attemptCount == 0) {
      return false;
    }

    // Backoff exponencial: 30s, 60s, 120s, 240s, 480s
    final backoffSeconds = backoffBaseSeconds * (1 << (item.attemptCount - 1));
    final nextAttempt = item.lastAttemptAt!.add(
      Duration(seconds: backoffSeconds),
    );

    return DateTime.now().isBefore(nextAttempt);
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
