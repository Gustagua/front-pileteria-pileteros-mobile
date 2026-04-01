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
import '../../infra/sync/queue/models/report_queue_item.dart';
import '../../infra/sync/queue/queue_status.dart' as modular;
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
    required Box<ReportQueueItem> reportQueueBox,
    LoggerPort? logger,
  })  : _queueDataSource = queueDataSource,
        _draftsBox = draftsBox,
        _backgroundSyncService = backgroundSyncService,
        _reportQueueBox = reportQueueBox,
        _logger = logger ?? const NullLogger();

  final QueueLocalDataSource _queueDataSource;
  final Box<ReportDraftModel> _draftsBox;
  final BackgroundSyncService _backgroundSyncService;
  final Box<ReportQueueItem> _reportQueueBox;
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
      // Combinar legacy + modular
      final legacyItems = await _queueDataSource.getAllItems();
      final modularItems = _reportQueueBox.values
          .map(_mapReportQueueItemToDomain)
          .toList();
      return Result.success([...modularItems, ...legacyItems]);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<QueueItem>, Failure>> getPendingItems() async {
    try {
      final legacyItems = await _queueDataSource.getItemsByStatus(
        QueueItemStatus.pending,
      );
      final modularItems = _reportQueueBox.values
          .where((i) => i.status == modular.QueueStatus.pending)
          .map(_mapReportQueueItemToDomain)
          .toList();
      return Result.success([...modularItems, ...legacyItems]);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(
    String reporteId,
  ) async {
    try {
      // Buscar en modular primero
      for (final item in _reportQueueBox.values) {
        if (item.reporteLocalId == reporteId) {
          return Result.success(_mapReportQueueItemToDomain(item));
        }
      }
      // Fallback a legacy
      final item = await _queueDataSource.getQueueItemByReporte(reporteId);
      return Result.success(item);
    } catch (e) {
      return const Result.success(null);
    }
  }

  @override
  Future<Result<Map<QueueItemStatus, int>, Failure>> getQueueStats() async {
    try {
      final stats = await _queueDataSource.countByStatus();
      // Add modular counts
      for (final item in _reportQueueBox.values) {
        final domainStatus = _mapModularToDomainStatus(item.status);
        stats[domainStatus] = (stats[domainStatus] ?? 0) + 1;
      }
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
      // Verificar si ya está en cola (modular)
      for (final item in _reportQueueBox.values) {
        if (item.reporteLocalId == reporteId) {
          _logger.debug('Report already in modular queue', ctx: {
            'reporteId': reporteId,
            'status': item.status.name,
          });
          return Result.success(_mapReportQueueItemToDomain(item));
        }
      }

      // Verificar si ya está en cola (legacy)
      try {
        final existing = await _queueDataSource.getQueueItemByReporte(reporteId);
        if (existing != null) {
          _logger.debug('Report already in legacy queue', ctx: {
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

      _logger.debug('Enqueuing report (modular)', ctx: {
        'reporteId': reporteId,
        'mediciones': draft.mediciones.length,
        'tareas': draft.tareas.length,
        'productos': draft.productos.length,
        'fotos': draft.fotosPaths.length,
      });

      // Serializar draft a payload JSON
      final payload = _serializeDraftToPayload(draft);

      // Crear item en la cola modular
      final reportItem = ReportQueueItem.fromDraft(
        reporteLocalId: reporteId,
        piscinaId: draft.piscinaId,
        cuentaId: draft.cuentaId,
        fechaVisita: draft.fechaVisita,
        payload: payload.serialize(),
        imagePaths: List<String>.from(draft.fotosPaths),
      );

      await _reportQueueBox.put(reportItem.clientLocalId, reportItem);
      await _notifyQueueChanged();

      // Programar procesamiento inmediato via WorkManager
      await _backgroundSyncService.scheduleImmediateSync();

      _logger.info('Report enqueued successfully (modular)', ctx: {
        'reporteId': reporteId,
        'queueItemId': reportItem.clientLocalId,
      });

      return Result.success(_mapReportQueueItemToDomain(reportItem));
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
      // Try modular queue first
      final modularItem = _reportQueueBox.get(queueItemId);
      if (modularItem != null) {
        final updated = modularItem.copyWith(
          status: modular.QueueStatus.pending,
          attemptCount: 0,
          nextRetryAt: null,
          lastError: null,
        );
        await _reportQueueBox.put(queueItemId, updated);
        await _notifyQueueChanged();
        await _backgroundSyncService.scheduleImmediateSync();
        _logger.info('Modular queue item marked for retry', ctx: {
          'queueItemId': queueItemId,
        });
        return const Result.success(null);
      }

      // Fallback to legacy
      final item = await _queueDataSource.getQueueItemById(queueItemId);
      if (item == null) {
        return const Result.failure(
          NotFoundFailure(message: 'Item no encontrado'),
        );
      }

      await _queueDataSource.updateStatus(
        queueItemId,
        QueueItemStatus.pending,
      );
      await _notifyQueueChanged();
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
      // Try modular first
      if (_reportQueueBox.containsKey(queueItemId)) {
        await _reportQueueBox.delete(queueItemId);
        await _notifyQueueChanged();
        _logger.info('Modular queue item cancelled', ctx: {
          'queueItemId': queueItemId,
        });
        return const Result.success(null);
      }

      // Fallback to legacy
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
      // Clear legacy
      var count = await _queueDataSource.deleteCompleted();

      // Clear modular completed
      final completedKeys = _reportQueueBox.keys.where((key) {
        final item = _reportQueueBox.get(key);
        return item != null && item.status == modular.QueueStatus.completed;
      }).toList();
      for (final key in completedKeys) {
        await _reportQueueBox.delete(key);
        count++;
      }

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
    final legacyItems = await _queueDataSource.getAllItems();
    final modularItems = _reportQueueBox.values
        .map(_mapReportQueueItemToDomain)
        .toList();
    _queueController.add([...modularItems, ...legacyItems]);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MAPPERS
  // ══════════════════════════════════════════════════════════════════════════

  QueueItem _mapReportQueueItemToDomain(ReportQueueItem item) {
    return QueueItem(
      id: item.clientLocalId,
      reporteId: item.reporteLocalId,
      payload: item.payload,
      status: _mapModularToDomainStatus(item.status),
      createdAt: item.createdAt,
      attemptCount: item.attemptCount,
      errorMessage: item.lastError,
    );
  }

  QueueItemStatus _mapModularToDomainStatus(modular.QueueStatus status) {
    return switch (status) {
      modular.QueueStatus.pending => QueueItemStatus.pending,
      modular.QueueStatus.processing => QueueItemStatus.uploading,
      modular.QueueStatus.retrying => QueueItemStatus.failed,
      modular.QueueStatus.completed => QueueItemStatus.completed,
      modular.QueueStatus.failed => QueueItemStatus.failed,
    };
  }
}
