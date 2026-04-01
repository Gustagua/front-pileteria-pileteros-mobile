// lib/infra/sync/background_sync_service.dart
//
// Servicio de sincronización en background usando Workmanager.
// ÚNICO procesador de la cola de uploads - evita race conditions.

import 'package:hive_flutter/hive_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/constants/workmanager_ids.dart';
import '../../data/repositories/signed_upload_image_repository.dart';
import '../../domain/repositories/queue_repository.dart' as domain;
import '../edge_functions/edge_functions_service.dart';
import '../logging/logger_port.dart';
import '../logging/worker_logger.dart';
import '../network/connectivity_service.dart';
import '../notifications/worker_notification_service.dart';
import '../storage/adapters/adapters.dart';
import '../storage/hive_config.dart';
import '../storage/worker_supabase_client.dart';
import 'queue/models/add_product_queue_item.dart';
import 'queue/models/report_queue_item.dart';
import 'queue/models/visita_queue_item.dart';
import 'queue/models/stock_usage_queue_item.dart';
import 'queue/models/notification_retry_item.dart';
import 'queue/queue_orchestrator.dart';
import 'queue/queue_status.dart';
import 'queue/processors/add_product_processor.dart';
import 'queue/processors/report_processor.dart';
import 'queue/processors/visita_processor.dart';
import 'queue/processors/stock_usage_processor.dart';
import 'queue/processors/notification_processor.dart';
import 'queue_worker/connectivity_waiter.dart';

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
  // Drafts (10-14) — necesarios para legacy migration y draft cleanup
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
  // Legacy queue (15, 17, 18, 19) — necesarios para migración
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
  // Reportes modular (70)
  if (!Hive.isAdapterRegistered(70)) {
    Hive.registerAdapter(ReportQueueItemAdapter());
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// REPORT UPLOAD TASK
// ══════════════════════════════════════════════════════════════════════════════

/// Procesa la tarea de upload de reportes y colas modulares.
Future<bool> _processReportUploadTask() async {
  try {
    _workerLogger.info('Processing report upload task');

    // 1. Migrar items legacy pendientes al sistema modular
    await _migrateLegacyReports();

    // 2. Inicializar Supabase (necesario para todos los processors)
    final supabase = await WorkerSupabaseClient.initialize();
    if (supabase == null) {
      _workerLogger.info('Could not authenticate - skipping all uploads');
      return true;
    }
    _workerLogger.info('Authenticated successfully');

    // 3. Crear orchestrator con todos los processors modulares
    final imageUploadRepository = SignedUploadImageRepository(
      edgeFunctions: EdgeFunctionsService(supabase: supabase),
    );
    final orchestrator = QueueOrchestrator(logger: _workerLogger);

    orchestrator.registerAll([
      ReportProcessor(
        supabase: supabase,
        imageUploadRepository: imageUploadRepository,
        logger: _workerLogger,
      ),
      AddProductProcessor(supabase: supabase, logger: _workerLogger),
      VisitaProcessor(supabase: supabase, logger: _workerLogger),
      StockUsageProcessor(supabase: supabase, logger: _workerLogger),
      NotificationProcessor(supabase: supabase, logger: _workerLogger),
    ]);

    await orchestrator.initialize();

    // 4. Verificar si hay items pendientes en CUALQUIER cola
    final hasPending = await orchestrator.hasAnyPending();

    if (!hasPending) {
      _workerLogger.info('No pending items in any queue');
      await orchestrator.dispose();
      return true;
    }

    // 5. Inicializar notificaciones
    await WorkerNotificationService.initialize();
    await WorkerNotificationService.showProgress(
      state: QueueNotificationState.waitingConnection,
    );

    // 6. Esperar conexión
    final hasConnection = await ConnectivityWaiter().waitForConnection(
      timeout: const Duration(minutes: 5),
    );

    if (!hasConnection) {
      _workerLogger.warn('No connection after timeout, will retry later');
      await WorkerNotificationService.showProgress(
        state: QueueNotificationState.noConnection,
      );
      await orchestrator.dispose();
      return false;
    }

    // 7. Procesar TODAS las colas con orchestrator
    await WorkerNotificationService.showProgress(
      state: QueueNotificationState.uploading,
    );

    final summaries = await orchestrator.processAll();

    var successCount = 0;
    var failedCount = 0;
    for (final summary in summaries) {
      successCount += summary.successCount;
      failedCount += summary.failureCount;
    }

    // Limpiar items completados
    await orchestrator.cleanupAll();

    // 8. Notificación final
    if (successCount > 0 || failedCount > 0) {
      await WorkerNotificationService.showResult(
        successCount: successCount,
        failedCount: failedCount,
      );
    } else {
      await WorkerNotificationService.cancelProgress();
    }

    // 9. Cerrar recursos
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

// ══════════════════════════════════════════════════════════════════════════════
// LEGACY MIGRATION
// ══════════════════════════════════════════════════════════════════════════════

/// Migra items pendientes del legacy QueueItemModel al modular ReportQueueItem.
///
/// Se ejecuta al inicio de cada task. Items ya completados o fallidos
/// se eliminan del box legacy sin migrar.
Future<void> _migrateLegacyReports() async {
  Box<QueueItemModel>? legacyBox;
  try {
    legacyBox = await Hive.openBox<QueueItemModel>(HiveBoxes.queue);
    if (legacyBox.isEmpty) {
      await legacyBox.close();
      return;
    }

    final modularBox = await Hive.openBox<ReportQueueItem>(HiveBoxes.reportQueue);
    var migratedCount = 0;
    var cleanedCount = 0;
    final keysToDelete = <dynamic>[];

    for (final key in legacyBox.keys) {
      final item = legacyBox.get(key);
      if (item == null) continue;

      // Limpiar items terminados
      if (item.status == QueueItemStatus.completed ||
          item.status == QueueItemStatus.failed) {
        keysToDelete.add(key);
        cleanedCount++;
        continue;
      }

      // Migrar items pendientes/retrying/uploading
      if (item.payload.isNotEmpty) {
        try {
          final payload = domain.ReportUploadPayload.deserialize(item.payload);
          final modularItem = ReportQueueItem(
            clientLocalId: item.id,
            reporteLocalId: item.localId,
            piscinaId: payload.piscinaId,
            cuentaId: payload.cuentaId,
            fechaVisita: payload.fechaVisita,
            payload: item.payload,
            imagePaths: List<String>.from(payload.fotosPaths),
            status: QueueStatus.pending,
            attemptCount: 0,
            createdAt: item.createdAt,
          );
          await modularBox.put(modularItem.clientLocalId, modularItem);
          migratedCount++;
        } catch (e) {
          _workerLogger.warn('Failed to migrate legacy item', ctx: {
            'itemId': item.id,
            'error': e.toString(),
          });
        }
      }

      keysToDelete.add(key);
    }

    // Borrar todos los items legacy procesados
    for (final key in keysToDelete) {
      await legacyBox.delete(key);
    }

    if (migratedCount > 0 || cleanedCount > 0) {
      _workerLogger.info('Legacy migration complete', ctx: {
        'migrated': migratedCount,
        'cleaned': cleanedCount,
      });
    }

    await modularBox.close();
    await legacyBox.close();
  } catch (e) {
    _workerLogger.warn('Error during legacy migration', ctx: {
      'error': e.toString(),
    });
    await legacyBox?.close();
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
