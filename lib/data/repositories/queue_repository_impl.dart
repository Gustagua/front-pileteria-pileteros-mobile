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
import '../../infra/storage/hive_config.dart';
import '../../infra/sync/queue/models/report_queue_item.dart';
import '../../infra/sync/sync_trigger.dart';
import '../../infra/sync/queue/queue_status.dart' as modular;

/// Implementación de QueueRepository.
///
/// Solo maneja encolar, consultar y gestionar la cola.
/// El procesamiento real lo hace WorkManager via BackgroundSyncService.
class QueueRepositoryImpl implements QueueRepository {
  QueueRepositoryImpl({
    required Box<ReportDraftModel> draftsBox,
    required BackgroundSyncService backgroundSyncService,
    required Box<ReportQueueItem> reportQueueBox,
    LoggerPort? logger,
  })  : _draftsBox = draftsBox,
        _backgroundSyncService = backgroundSyncService,
        _reportQueueBox = reportQueueBox,
        _logger = logger ?? const NullLogger();

  final Box<ReportDraftModel> _draftsBox;
  final BackgroundSyncService _backgroundSyncService;
  // No es final — refreshFromDisk() necesita reasignar tras cerrar y reabrir.
  Box<ReportQueueItem> _reportQueueBox;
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
      final modularItems = _reportQueueBox.values
          .map(_mapReportQueueItemToDomain)
          .toList();
      return Result.success(modularItems);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<QueueItem>, Failure>> getPendingItems() async {
    try {
      final modularItems = _reportQueueBox.values
          .where((i) => i.status == modular.QueueStatus.pending)
          .map(_mapReportQueueItemToDomain)
          .toList();
      return Result.success(modularItems);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(
    String reporteId,
  ) async {
    try {
      for (final item in _reportQueueBox.values) {
        if (item.reporteLocalId == reporteId) {
          return Result.success(_mapReportQueueItemToDomain(item));
        }
      }
      return const Result.success(null);
    } catch (e) {
      return const Result.success(null);
    }
  }

  @override
  Future<Result<Map<QueueItemStatus, int>, Failure>> getQueueStats() async {
    try {
      final stats = <QueueItemStatus, int>{
        QueueItemStatus.pending: 0,
        QueueItemStatus.uploading: 0,
        QueueItemStatus.failed: 0,
        QueueItemStatus.completed: 0,
      };

      for (final item in _reportQueueBox.values) {
        final domainStatus = _mapModularToDomainStatus(item.status);
        stats[domainStatus] = (stats[domainStatus] ?? 0) + 1;
      }
      return Result.success(stats);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  /// True si hay reportes sin terminar (pendientes, reintentando o en proceso).
  ///
  /// Lo usa [SyncTrigger] para decidir si al abrir la app hay algo que subir.
  /// La box puede estar un poco atrasada respecto del worker: a lo sumo se pide
  /// una corrida de más, que sale sin hacer nada.
  bool get hasUnfinishedItems {
    try {
      return anyQueueItemOutstanding(_reportQueueBox.values);
    } catch (_) {
      // Box cerrada o ilegible: ante la duda se pide la corrida (inocua).
      return true;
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

      // Programar procesamiento inmediato via WorkManager. El ítem ya está
      // guardado en la cola: si programar falla, el reporte igual sale en la
      // próxima corrida del worker, así que no se informa como fallo de
      // encolado (D-12).
      try {
        await _backgroundSyncService.scheduleImmediateSync();
      } catch (e) {
        _logger.warn('Could not schedule immediate sync after enqueue', ctx: {
          'reporteId': reporteId,
          'error': e.toString(),
        });
      }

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
      return const Result.failure(
        NotFoundFailure(message: 'Item no encontrado'),
      );
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> cancel(String queueItemId) async {
    try {
      if (_reportQueueBox.containsKey(queueItemId)) {
        await _reportQueueBox.delete(queueItemId);
        await _notifyQueueChanged();
        _logger.info('Modular queue item cancelled', ctx: {
          'queueItemId': queueItemId,
        });
        return const Result.success(null);
      }
      return const Result.failure(
        NotFoundFailure(message: 'Item no encontrado'),
      );
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<int, Failure>> clearCompleted() async {
    try {
      var count = 0;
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

  @override
  Future<Result<void, Failure>> refreshFromDisk() async {
    try {
      // Cerrar el box actual para descartar la cache en memoria...
      if (_reportQueueBox.isOpen) {
        await _reportQueueBox.close();
      }
      // ...y reabrirlo para que Hive lea el estado real del disco.
      // Necesario cuando WorkManager procesó items en un isolate separado.
      _reportQueueBox = await Hive.openBox<ReportQueueItem>(
        HiveBoxes.reportQueue,
      );
      return const Result.success(null);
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
    final modularItems = _reportQueueBox.values
        .map(_mapReportQueueItemToDomain)
        .toList();
    _queueController.add(modularItems);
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
