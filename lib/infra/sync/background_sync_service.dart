// lib/infra/sync/background_sync_service.dart
//
// Servicio de sincronización en background usando Workmanager.
// ÚNICO procesador de la cola de uploads - evita race conditions.

import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/constants/workmanager_ids.dart';
import '../../data/repositories/r2_image_upload_repository.dart';
import '../../data/repositories/supabase_storage_image_upload_repository.dart';
import '../../domain/repositories/image_upload_repository.dart';
import '../../domain/repositories/queue_repository.dart' as domain;
import '../logging/logger_port.dart';
import '../logging/worker_logger.dart';
import '../network/connectivity_service.dart';
import '../notifications/worker_notification_service.dart';
import '../storage/adapters/adapters.dart';
import '../storage/hive_config.dart';
import '../storage/worker_supabase_client.dart';
import 'queue/models/add_product_queue_item.dart';
import 'queue/models/visita_queue_item.dart';
import 'queue/models/stock_usage_queue_item.dart';
import 'queue/models/notification_retry_item.dart';
import 'queue/queue_orchestrator.dart';
import 'queue/queue_status.dart';
import 'queue/processors/add_product_processor.dart';
import 'queue/processors/visita_processor.dart';
import 'queue/processors/stock_usage_processor.dart';
import 'queue/processors/notification_processor.dart';
import 'queue_worker/connectivity_waiter.dart';
import 'queue_worker/image_uploader.dart';

/// Configuración de sincronización en background.
class BackgroundSyncConfig {
  const BackgroundSyncConfig({
    this.syncIntervalMinutes = 15,
    this.initialDelaySeconds = 30,
    this.requiresNetwork = true,
    this.requiresCharging = false,
    this.requiresDeviceIdle = false,
  });

  final int syncIntervalMinutes;
  final int initialDelaySeconds;
  final bool requiresNetwork;
  final bool requiresCharging;
  final bool requiresDeviceIdle;
}

/// Servicio de sincronización en background usando Workmanager.
/// 
/// Este es el ÚNICO procesador de la cola de uploads.
/// Funciona tanto con la app abierta como cerrada.
class BackgroundSyncService {
  BackgroundSyncService({
    required LoggerPort logger,
    required ConnectivityService connectivityService,
    this.config = const BackgroundSyncConfig(),
  })  : _logger = logger,
        _connectivityService = connectivityService;

  static const String taskName = 'gpg_background_sync';
  static const String taskTag = 'sync';

  final LoggerPort _logger;
  // ignore: unused_field
  final ConnectivityService _connectivityService;
  final BackgroundSyncConfig config;

  bool _isInitialized = false;

  /// Inicializa el servicio de background sync.
  Future<void> initialize() async {
    if (_isInitialized) return;

    _logger.info('Initializing background sync service');

    await Workmanager().initialize(
      _callbackDispatcher,
    );

    _isInitialized = true;
    _logger.info('Background sync service initialized');
  }

  /// Programa la sincronización periódica de reportes.
  Future<void> schedulePeriodicSync() async {
    if (!_isInitialized) {
      await initialize();
    }

    _logger.info('Scheduling periodic report upload', ctx: {
      'interval_minutes': config.syncIntervalMinutes,
    });

    // Programar upload de reportes cada 15 minutos
    await Workmanager().registerPeriodicTask(
      WorkmanagerIds.reportUploadTask,
      WorkmanagerIds.reportUploadTask,
      frequency: Duration(minutes: config.syncIntervalMinutes),
      initialDelay: Duration(seconds: config.initialDelaySeconds),
      constraints: Constraints(
        networkType: NetworkType.connected,
        requiresBatteryNotLow: true,
      ),
      tag: taskTag,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.replace,
    );

    // Programar limpieza de drafts una vez al día
    await Workmanager().registerPeriodicTask(
      WorkmanagerIds.draftCleanupTask,
      WorkmanagerIds.draftCleanupTask,
      frequency: const Duration(hours: 24),
      initialDelay: const Duration(hours: 1),
      constraints: Constraints(
        networkType: NetworkType.notRequired,
        requiresBatteryNotLow: true,
        requiresDeviceIdle: true,
      ),
      tag: taskTag,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );

    _logger.info('Background tasks scheduled');
  }

  /// Programa una sincronización única inmediata.
  /// 
  /// Llamar después de encolar un reporte para que se procese pronto.
  Future<void> scheduleImmediateSync() async {
    if (!_isInitialized) {
      await initialize();
    }

    _logger.info('Scheduling immediate sync');

    // Registrar tarea one-off que se ejecuta lo antes posible
    await Workmanager().registerOneOffTask(
      '${WorkmanagerIds.reportUploadTask}_immediate_${DateTime.now().millisecondsSinceEpoch}',
      WorkmanagerIds.reportUploadTask,
      constraints: Constraints(
        networkType: NetworkType.connected,
      ),
      tag: taskTag,
    );
  }

  /// Cancela la sincronización en background.
  Future<void> cancelSync() async {
    _logger.info('Canceling background sync');
    await Workmanager().cancelByTag(taskTag);
  }

  /// Cancela todas las tareas en background.
  Future<void> cancelAll() async {
    _logger.info('Canceling all background tasks');
    await Workmanager().cancelAll();
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// WORKMANAGER CALLBACK DISPATCHER
// ══════════════════════════════════════════════════════════════════════════════

/// Callback dispatcher para Workmanager.
///
/// Esta función debe ser top-level (no puede ser método de instancia).
/// Se ejecuta en un isolate separado, por lo que debemos reinicializar
/// todas las dependencias.
/// Logger para uso dentro del isolate de Workmanager.
const _workerLogger = WorkerLogger();

@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      _workerLogger.info('Starting task', ctx: {'task': taskName});

      // 1. Inicializar Hive para este isolate
      await Hive.initFlutter();
      _registerHiveAdapters();

      // 2. Procesar según el tipo de tarea
      switch (taskName) {
        case WorkmanagerIds.reportUploadTask:
          return await _processReportUploadTask();
        case WorkmanagerIds.catalogSyncTask:
          // TODO: Implementar catalog sync task
          return true;
        case WorkmanagerIds.draftCleanupTask:
          return await _processDraftCleanupTask();
        default:
          // Tareas con sufijo _immediate son uploads inmediatos
          if (taskName.startsWith(WorkmanagerIds.reportUploadTask)) {
            return await _processReportUploadTask();
          }
          _workerLogger.warn('Unknown task', ctx: {'task': taskName});
          return true;
      }
    } catch (e, st) {
      _workerLogger.error(
        'Error in task',
        exception: e,
        stackTrace: st,
        ctx: {'task': taskName},
      );
      return false;
    } finally {
      await WorkerSupabaseClient.close();
      await Hive.close();
    }
  });
}

/// Registra los adapters de Hive necesarios para el worker.
void _registerHiveAdapters() {
  if (!Hive.isAdapterRegistered(10)) {
    Hive.registerAdapter(ReportDraftModelAdapter());
  }
  if (!Hive.isAdapterRegistered(11)) {
    Hive.registerAdapter(DraftPropiedadItemAdapter());
  }
  if (!Hive.isAdapterRegistered(12)) {
    Hive.registerAdapter(DraftTareaItemAdapter());
  }
  if (!Hive.isAdapterRegistered(13)) {
    Hive.registerAdapter(DraftProductoItemAdapter());
  }
  if (!Hive.isAdapterRegistered(14)) {
    Hive.registerAdapter(DraftMedicionItemAdapter());
  }
  if (!Hive.isAdapterRegistered(15)) {
    Hive.registerAdapter(QueueItemModelAdapter());
  }
  if (!Hive.isAdapterRegistered(17)) {
    Hive.registerAdapter(QueueItemTypeAdapter());
  }
  if (!Hive.isAdapterRegistered(18)) {
    Hive.registerAdapter(QueueItemStatusAdapter());
  }
  if (!Hive.isAdapterRegistered(19)) {
    Hive.registerAdapter(DraftStatusAdapter());
  }
  // QueueStatus (64)
  if (!Hive.isAdapterRegistered(64)) {
    Hive.registerAdapter(QueueStatusAdapter());
  }
  // Colas modulares
  if (!Hive.isAdapterRegistered(60)) {
    Hive.registerAdapter(VisitaQueueItemAdapter());
  }
  if (!Hive.isAdapterRegistered(61)) {
    Hive.registerAdapter(StockUsageQueueItemAdapter());
  }
  if (!Hive.isAdapterRegistered(62)) {
    Hive.registerAdapter(NotificationRetryItemAdapter());
  }
  if (!Hive.isAdapterRegistered(69)) {
    Hive.registerAdapter(AddProductQueueItemAdapter());
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// REPORT UPLOAD TASK
// ══════════════════════════════════════════════════════════════════════════════

/// Procesa la tarea de upload de reportes y colas modulares.
Future<bool> _processReportUploadTask() async {
  try {
    _workerLogger.info('Processing report upload task');

    // 1. Verificar reportes legacy (todavía usa sistema viejo)
    final queueBox = await Hive.openBox<QueueItemModel>(HiveBoxes.queue);
    final pendingReports = _getPendingItems(queueBox);
    _workerLogger.info('Found pending legacy reports', ctx: {'count': pendingReports.length});

    // 2. Inicializar Supabase primero (necesario para orchestrator)
    final supabase = await WorkerSupabaseClient.initialize();
    if (supabase == null) {
      _workerLogger.info('Could not authenticate - skipping all uploads');
      await queueBox.close();
      return true; // No es error, simplemente no hay auth
    }
    _workerLogger.info('Authenticated successfully');

    // 3. Crear orchestrator con todos los processors modulares
    final orchestrator = QueueOrchestrator(logger: _workerLogger);
    
    // Registrar processors (se procesan en orden de prioridad)
    orchestrator.registerAll([
      AddProductProcessor(supabase: supabase, logger: _workerLogger),
      VisitaProcessor(supabase: supabase, logger: _workerLogger),
      StockUsageProcessor(supabase: supabase, logger: _workerLogger),
      NotificationProcessor(supabase: supabase, logger: _workerLogger),
    ]);

    await orchestrator.initialize();

    // 4. Verificar si hay items pendientes en CUALQUIER cola
    final hasPendingModular = await orchestrator.hasAnyPending();
    final totalPending = pendingReports.length + (hasPendingModular ? 1 : 0);

    if (totalPending == 0) {
      _workerLogger.info('No pending items in any queue');
      await queueBox.close();
      await orchestrator.dispose();
      return true;
    }

    // 5. Inicializar notificaciones
    await WorkerNotificationService.initialize();
    await WorkerNotificationService.showProgress(
      state: QueueNotificationState.waitingConnection,
      total: totalPending,
      pendingCount: totalPending,
    );

    // 6. Esperar conexión
    final hasConnection = await ConnectivityWaiter().waitForConnection(
      timeout: const Duration(minutes: 5),
    );

    if (!hasConnection) {
      _workerLogger.warn('No connection after timeout, will retry later');
      await WorkerNotificationService.showProgress(
        state: QueueNotificationState.noConnection,
        pendingCount: totalPending,
      );
      await queueBox.close();
      await orchestrator.dispose();
      return false;
    }

    var successCount = 0;
    var failedCount = 0;

    // 7. Procesar reportes legacy (si hay)
    if (pendingReports.isNotEmpty) {
      final mappingsBox = await Hive.openBox<dynamic>(HiveBoxes.mappings);
      final imageUploadRepository = _createImageUploadRepository(supabase);

      await WorkerNotificationService.showProgress(
        state: QueueNotificationState.uploading,
        current: 0,
        total: totalPending,
      );

      final completedIds = <String>[];
      final skippedImages = <SkippedImage>[];

      for (var i = 0; i < pendingReports.length; i++) {
        final item = pendingReports[i];

        await WorkerNotificationService.showProgress(
          state: QueueNotificationState.uploading,
          current: i + 1,
          total: totalPending,
        );

        final result = await _processItem(
          item: item,
          queueBox: queueBox,
          mappingsBox: mappingsBox,
          imageUploadRepository: imageUploadRepository,
          supabase: supabase,
          onImagesSkipped: (skipped) => skippedImages.addAll(skipped),
        );

        switch (result) {
          case _UploadSuccess(:final remoteId, :final alreadyExists):
            successCount++;
            completedIds.add(item.id);
            _workerLogger.info('Upload success', ctx: {
              'local_id': item.localId,
              'remote_id': remoteId,
              'already_exists': alreadyExists,
            });

          case _UploadRetryLater():
            break;

          case _UploadPermanentFailure():
            failedCount++;
        }
      }

      for (final id in completedIds) {
        await queueBox.delete(id);
      }

      if (skippedImages.isNotEmpty) {
        _workerLogger.info('Images were skipped', ctx: {
          'count': skippedImages.length,
        });
      }

      await mappingsBox.close();
    }

    // 8. Procesar TODAS las colas modulares con orchestrator
    final summaries = await orchestrator.processAll();
    
    // Agregar resultados
    for (final summary in summaries) {
      successCount += summary.successCount;
      failedCount += summary.failureCount;
    }

    // Limpiar items completados
    await orchestrator.cleanupAll();

    // 9. Notificación final
    if (successCount > 0 || failedCount > 0) {
      await WorkerNotificationService.showResult(
        successCount: successCount,
        failedCount: failedCount,
      );
    } else {
      await WorkerNotificationService.cancelProgress();
    }

    // 10. Cerrar recursos
    await queueBox.close();
    await orchestrator.dispose();

    _workerLogger.info('Upload complete', ctx: {
      'success_count': successCount,
      'failed_count': failedCount,
    });

    return true;
  } catch (e, st) {
    _workerLogger.error(
      'Error processing upload',
      exception: e,
      stackTrace: st,
    );
    await WorkerNotificationService.showResult(
      failedCount: 1,
      errorMessage: 'Error inesperado: $e',
    );
    return false;
  }
}

/// Factory para crear el repositorio de imágenes según el entorno.
/// Se usa en el worker donde no tenemos acceso al ServiceLocator.
ImageUploadRepository _createImageUploadRepository(SupabaseClient supabase) {
  final isLocal = EnvironmentConfig.current == GustaguaEnvironment.local;

  if (isLocal) {
    _workerLogger.info('Usando Supabase Storage para imágenes (local)', ctx: {
      'event': 'image_repo_init',
      'backend': 'supabase_storage',
    });
    return SupabaseStorageImageUploadRepository(client: supabase);
  }

  _workerLogger.info('Usando Cloudflare R2 para imágenes', ctx: {
    'event': 'image_repo_init',
    'backend': 'cloudflare_r2',
    'environment': EnvironmentConfig.current.name,
  });
  return R2ImageUploadRepository();
}

/// Obtiene items pendientes de procesar.
List<QueueItemModel> _getPendingItems(Box<QueueItemModel> box) {
  final items = <QueueItemModel>[];
  final now = DateTime.now();

  for (final key in box.keys) {
    final item = box.get(key);
    if (item == null) continue;

    // Items pendientes
    if (item.status == QueueItemStatus.pending) {
      items.add(item);
      continue;
    }

    // Items en retry que ya pueden reintentarse
    if (item.status == QueueItemStatus.retrying) {
      final nextRetry = item.nextRetryAt;
      if (nextRetry == null || nextRetry.isBefore(now)) {
        items.add(item);
      }
    }
  }

  // Ordenar por createdAt (FIFO)
  items.sort((a, b) => a.createdAt.compareTo(b.createdAt));

  return items;
}

/// Procesa un item individual de la cola.
Future<_UploadResult> _processItem({
  required QueueItemModel item,
  required Box<QueueItemModel> queueBox,
  required Box<dynamic> mappingsBox,
  required ImageUploadRepository imageUploadRepository,
  required SupabaseClient supabase,
  void Function(List<SkippedImage>)? onImagesSkipped,
}) async {
  try {
    // Marcar como uploading
    await _updateItemStatus(queueBox, item, QueueItemStatus.uploading);

    // Validar payload
    if (item.payload.isEmpty) {
      await _markItemFailed(queueBox, item, 'Payload vacío');
      return const _UploadPermanentFailure(reason: 'Payload vacío');
    }

    // Deserializar payload
    final payload = domain.ReportUploadPayload.deserialize(item.payload);

    // 1. Subir imágenes usando ImageUploader con repositorio inyectado
    final imageUploader = ImageUploader(repository: imageUploadRepository);
    final imageResult = await imageUploader.uploadAll(
      localPaths: payload.fotosPaths,
      reportLocalId: payload.localId,
    );

    // Manejar resultado de imágenes
    final List<String> imageUrls;
    switch (imageResult) {
      case ImageUploadTransientError(:final reason, :final failedPath):
        // Error transitorio: reintentar todo el item
        return await _handleTransientError(
          queueBox,
          item,
          'Error subiendo imagen ($failedPath): $reason',
        );
      case ImageUploadSuccess(:final urls):
        imageUrls = urls;
      case ImageUploadPartialSuccess(:final urls, :final skippedImages):
        imageUrls = urls;
        onImagesSkipped?.call(skippedImages);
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

    return _UploadSuccess(remoteId: remoteId, alreadyExists: alreadyExists);

  } on SocketException catch (e) {
    return await _handleTransientError(queueBox, item, 'Sin conexión: $e');
  } on TimeoutException catch (e) {
    return await _handleTransientError(queueBox, item, 'Timeout: $e');
  } on PostgrestException catch (e) {
    return await _handlePostgrestError(queueBox, item, e);
  } catch (e) {
    return await _handleUnknownError(queueBox, item, e.toString());
  }
}

/// Construye el payload para la función RPC submit_reporte.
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
    // Filtrar medición tipo 6 (estado_piscina) - ahora va en p_estado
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

// ══════════════════════════════════════════════════════════════════════════════
// ERROR HANDLING
// ══════════════════════════════════════════════════════════════════════════════

Future<_UploadResult> _handleTransientError(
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

  return _UploadRetryLater(reason: error, delay: delay);
}

Future<_UploadResult> _handlePostgrestError(
  Box<QueueItemModel> queueBox,
  QueueItemModel item,
  PostgrestException e,
) async {
  // 409 Conflict: idempotencia (ya existe)
  if (e.code == '409' || e.message.contains('already exists')) {
    final completed = item.copyWith(
      status: QueueItemStatus.completed,
      lastAttemptAt: DateTime.now(),
    );
    await queueBox.put(item.id, completed);
    return const _UploadSuccess(remoteId: 0, alreadyExists: true);
  }

  // 401: intentar refresh
  if (e.code == '401') {
    try {
      final refreshed = await WorkerSupabaseClient.refreshSession();
      if (refreshed) {
        return await _handleTransientError(queueBox, item, 'Auth refresh');
      }
    } catch (_) {}
    return await _handleTransientError(queueBox, item, 'Auth error');
  }

  // 400, 404, 422: permanentes
  if (e.code == '400' || e.code == '404' || e.code == '422') {
    await _markItemFailed(queueBox, item, e.toString());
    return _UploadPermanentFailure(reason: e.toString());
  }

  return await _handleTransientError(queueBox, item, e.toString());
}

Future<_UploadResult> _handleUnknownError(
  Box<QueueItemModel> queueBox,
  QueueItemModel item,
  String error,
) async {
  if (item.retryCount >= item.maxRetries) {
    await _markItemFailed(queueBox, item, error);
    return _UploadPermanentFailure(reason: error);
  }
  return await _handleTransientError(queueBox, item, error);
}

Future<void> _updateItemStatus(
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

Future<void> _markItemFailed(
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

/// Elimina las imágenes locales después de subirlas exitosamente.
Future<void> _deleteLocalImages(List<String> localPaths) async {
  for (final path in localPaths) {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
        _workerLogger.debug('Local image deleted', ctx: {'path': path});
      }
    } catch (e) {
      // No es crítico
      _workerLogger.debug('Error deleting local image', ctx: {
        'path': path,
        'error': e.toString(),
      });
    }
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// DRAFT CLEANUP TASK
// ══════════════════════════════════════════════════════════════════════════════

/// Procesa la tarea de limpieza de drafts.
Future<bool> _processDraftCleanupTask() async {
  try {
    _workerLogger.info('Processing draft cleanup task');

    final draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    final now = DateTime.now();
    var deletedCount = 0;

    final keysToDelete = <dynamic>[];
    for (final key in draftsBox.keys) {
      final draft = draftsBox.get(key);
      if (draft == null) continue;

      // Limpiar drafts completados antiguos (>7 días)
      if (draft.status == DraftStatus.complete ||
          // ignore: deprecated_member_use_from_same_package
          draft.status == DraftStatus.complete) {
        final age = now.difference(draft.createdAt);
        if (age.inDays > 7) {
          keysToDelete.add(key);
        }
        continue;
      }

      // Limpiar drafts vacíos antiguos (>7 días)
      if (draft.status == DraftStatus.empty) {
        final age = now.difference(draft.createdAt);
        if (age.inDays > 7) {
          keysToDelete.add(key);
        }
      }
    }

    for (final key in keysToDelete) {
      await draftsBox.delete(key);
      deletedCount++;
    }

    _workerLogger.info('Draft cleanup complete', ctx: {'deleted_count': deletedCount});

    await draftsBox.close();
    return true;
  } catch (e) {
    _workerLogger.error('Error cleaning drafts', exception: e);
    return false;
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// UPLOAD RESULT TYPES
// ══════════════════════════════════════════════════════════════════════════════

sealed class _UploadResult {
  const _UploadResult();
}

class _UploadSuccess extends _UploadResult {
  const _UploadSuccess({required this.remoteId, this.alreadyExists = false});
  final int remoteId;
  final bool alreadyExists;
}

class _UploadRetryLater extends _UploadResult {
  const _UploadRetryLater({required this.reason, required this.delay});
  final String reason;
  final Duration delay;
}

class _UploadPermanentFailure extends _UploadResult {
  const _UploadPermanentFailure({required this.reason});
  final String reason;
}

// ══════════════════════════════════════════════════════════════════════════════
// HELPERS
// ══════════════════════════════════════════════════════════════════════════════

/// Convierte el índice numérico de estadoPiscina a string para el enum de la DB.
/// 0 = muy_malo, 1 = malo, 2 = regular, 3 = bueno, 4 = excelente
String _estadoPiscinaToString(int? estado) {
  return switch (estado) {
    0 => 'muy_malo',
    1 => 'malo',
    2 => 'regular',
    3 => 'bueno',
    4 => 'excelente',
    _ => 'regular', // Default
  };
}