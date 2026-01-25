// lib/data/repositories/queue_repository_impl.dart
//
// Implementación simplificada de QueueRepository.
// Solo maneja: encolar, consultar, gestionar (retry/cancel).
// El procesamiento real lo hace BackgroundSyncService (WorkManager).

import 'dart:async';

import 'package:hive/hive.dart';

import '../../domain/core/result.dart';
import '../../domain/repositories/queue_repository.dart';
import '../../infra/logging/logger_port.dart';
import '../../infra/storage/adapters/report_draft_model.dart';
import '../../infra/sync/background_sync_service.dart';
import '../datasources/queue_datasource.dart';

/// Implementación de QueueRepository.
/// 
/// Solo maneja encolar, consultar y gestionar la cola.
/// El procesamiento real lo hace WorkManager via BackgroundSyncService.
class QueueRepositoryImpl implements QueueRepository {
  QueueRepositoryImpl({
    required QueueLocalDataSource queueDataSource,
    required Box<ReportDraftModel> draftsBox,
    required BackgroundSyncService backgroundSyncService,
    LoggerPort? logger,
  })  : _queueDataSource = queueDataSource,
        _draftsBox = draftsBox,
        _backgroundSyncService = backgroundSyncService,
        _logger = logger ?? const NullLogger();

  final QueueLocalDataSource _queueDataSource;
  final Box<ReportDraftModel> _draftsBox;
  final BackgroundSyncService _backgroundSyncService;
  final LoggerPort _logger;

  /// Controllers para streams reactivos.
  final _queueController = StreamController<List<QueueItem>>.broadcast();
  final _completedController = StreamController<QueueItem>.broadcast();

  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS
  // ══════════════════════════════════════════════════════════════════════════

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

  // ══════════════════════════════════════════════════════════════════════════
  // OPERACIONES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<QueueItem, Failure>> enqueue(String reporteId) async {
    try {
      // Verificar si ya está en cola
      try {
        final existing = await _queueDataSource.getQueueItemByReporte(reporteId);
        if (existing != null) {
          _logger.debug('Report already in queue', ctx: {
            'reporteId': reporteId,
            'status': existing.status.name,
          });
          return Result.success(existing);
        }
      } catch (_) {
        // No existe, continuar
      }

      // Forzar lectura fresca desde disco
      await _draftsBox.flush();
      
      // Leer el draft y serializar al payload
      final draft = _draftsBox.get(reporteId);
      if (draft == null) {
        return Result.failure(
          NotFoundFailure(message: 'Draft no encontrado: $reporteId'),
        );
      }

      _logger.debug('Enqueuing report', ctx: {
        'reporteId': reporteId,
        'mediciones': draft.mediciones.length,
        'tareas': draft.tareas.length,
        'productos': draft.productos.length,
        'fotos': draft.fotosPaths.length,
      });

      // Serializar draft a payload JSON
      final payload = _serializeDraftToPayload(draft);

      final item = QueueItem(
        id: 'queue_${DateTime.now().millisecondsSinceEpoch}',
        reporteId: reporteId,
        payload: payload.serialize(),
        status: QueueItemStatus.pending,
        createdAt: DateTime.now(),
      );

      await _queueDataSource.saveQueueItem(item);
      await _notifyQueueChanged();

      // Programar procesamiento inmediato via WorkManager
      await _backgroundSyncService.scheduleImmediateSync();

      _logger.info('Report enqueued successfully', ctx: {
        'reporteId': reporteId,
        'queueItemId': item.id,
      });

      return Result.success(item);
    } catch (e) {
      _logger.error('Failed to enqueue report', ctx: {
        'reporteId': reporteId,
        'error': e.toString(),
      });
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
  Future<Result<void, Failure>> retry(String queueItemId) async {
    try {
      final item = await _queueDataSource.getQueueItemById(queueItemId);
      if (item == null) {
        return const Result.failure(
          NotFoundFailure(message: 'Item no encontrado'),
        );
      }

      // Reset del contador de intentos y marcar como pending
      await _queueDataSource.updateStatus(
        queueItemId,
        QueueItemStatus.pending,
      );
      await _notifyQueueChanged();

      // Programar procesamiento inmediato
      await _backgroundSyncService.scheduleImmediateSync();

      _logger.info('Queue item marked for retry', ctx: {
        'queueItemId': queueItemId,
      });

      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> cancel(String queueItemId) async {
    try {
      await _queueDataSource.deleteQueueItem(queueItemId);
      await _notifyQueueChanged();

      _logger.info('Queue item cancelled', ctx: {
        'queueItemId': queueItemId,
      });

      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<int, Failure>> clearCompleted() async {
    try {
      final count = await _queueDataSource.deleteCompleted();
      await _notifyQueueChanged();

      _logger.info('Cleared completed items', ctx: {
        'count': count,
      });

      return Result.success(count);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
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
