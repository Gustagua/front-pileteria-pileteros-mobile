// lib/infra/sync/background_sync_service.dart
//
// Servicio de sincronización en background usando Workmanager.
// ÚNICO procesador de la cola de uploads - evita race conditions.

import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/constants/workmanager_ids.dart';
import '../../data/repositories/signed_upload_image_repository.dart';
import '../../data/services/diagnostics_collector.dart';
import '../edge_functions/edge_functions_service.dart';
import '../logging/logger_port.dart';
import '../logging/models/log_entry.dart';
import '../logging/persistent_logger.dart';
import '../logging/worker_logger.dart';
import '../network/connectivity_service.dart';
import '../notifications/worker_notification_service.dart';
import '../storage/adapters/adapters.dart';
import '../storage/hive_config.dart';
import '../storage/worker_supabase_client.dart';
import 'draft_cleanup.dart';
import 'queue/models/add_product_queue_item.dart';
import 'queue/models/report_queue_item.dart';
import 'queue/models/visita_queue_item.dart';
import 'queue/models/stock_usage_queue_item.dart';
import 'queue/models/notification_retry_item.dart';
import 'queue/queue_orchestrator.dart';
import 'queue/queue_status.dart';
import 'queue/processors/report_processor.dart';
import 'queue/processors/stock_usage_processor.dart';
import 'queue/processors/notification_processor.dart';
import 'immediate_sync_scheduler.dart';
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
class BackgroundSyncService implements ImmediateSyncScheduler {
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
    // NOTA: NO usamos requiresBatteryNotLow: subir reportes es critico para
    // el negocio. Un piletero con bateria <20% (o iPhone con bateria degradada
    // en Low Power Mode permanente) NO debe quedarse sin sincronizar.
    await Workmanager().registerPeriodicTask(
      WorkmanagerIds.reportUploadTask,
      WorkmanagerIds.reportUploadTask,
      frequency: Duration(minutes: config.syncIntervalMinutes),
      initialDelay: Duration(seconds: config.initialDelaySeconds),
      constraints: Constraints(
        networkType: NetworkType.connected,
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
  /// Usa nombre fijo + ExistingWorkPolicy.replace para que múltiples llamadas
  /// consecutivas no acumulen decenas de tasks en WorkManager.
  @override
  Future<void> scheduleImmediateSync() async {
    if (!_isInitialized) {
      await initialize();
    }

    _logger.info('Scheduling immediate sync');

    await Workmanager().registerOneOffTask(
      '${WorkmanagerIds.reportUploadTask}_immediate',
      WorkmanagerIds.reportUploadTask,
      // KEEP evita cancelar una corrida ya en curso.
      // Si ya hay una immediate pendiente/ejecutando, se reutiliza esa.
      existingWorkPolicy: ExistingWorkPolicy.keep,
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
/// todas las dependencias. El logger se crea dentro del dispatcher
/// (PersistentLogger sobre Hive) y se propaga a las funciones de task.
@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    // runId agrupa todos los logs de esta corrida del worker.
    final runId = const Uuid().v4().substring(0, 8);
    // Logger temporal antes de abrir Hive (no persiste, solo consola).
    const tempLogger = WorkerLogger();
    LoggerPort logger = tempLogger;
    Box<LogEntry>? logsBox;
    Box<dynamic>? configBox;

    try {
      tempLogger.info('Starting task', ctx: {'task': taskName, 'run_id': runId});

      // 1. Inicializar Hive para este isolate
      await Hive.initFlutter();
      _registerHiveAdapters();

      // 2. Abrir box de logs y config; promover a PersistentLogger.
      try {
        logsBox = await Hive.openBox<LogEntry>(kWorkerLogsBoxName);
        logger = PersistentLogger(
          inner: tempLogger,
          box: logsBox,
          source: 'worker',
          runId: runId,
          tag: 'GPG/worker',
        );
      } catch (e) {
        tempLogger.warn(
          'Could not open worker_logs_box, logs not persisted',
          ctx: {'error': e.toString()},
        );
      }
      try {
        configBox = await Hive.openBox<dynamic>('config');
      } catch (_) {
        // No critico — solo bloquea el lastSuccessfulRunAt.
      }

      logger.info('Worker run started', ctx: {
        'task': taskName,
        'run_id': runId,
      });

      // 3. Procesar según el tipo de tarea
      switch (taskName) {
        case WorkmanagerIds.reportUploadTask:
          return await _processReportUploadTask(logger, configBox);
        case WorkmanagerIds.catalogSyncTask:
          // TODO: Implementar catalog sync task
          return true;
        case WorkmanagerIds.draftCleanupTask:
          return await _processDraftCleanupTask(logger);
        default:
          // Tareas con sufijo _immediate son uploads inmediatos
          if (taskName.startsWith(WorkmanagerIds.reportUploadTask)) {
            return await _processReportUploadTask(logger, configBox);
          }
          logger.warn('Unknown task', ctx: {'task': taskName});
          return true;
      }
    } catch (e, st) {
      logger.error(
        'Error in task',
        exception: e,
        stackTrace: st,
        ctx: {'task': taskName, 'run_id': runId},
      );
      return false;
    } finally {
      await WorkerSupabaseClient.close();
      await logsBox?.close();
      await configBox?.close();
      await Hive.close();
    }
  });
}

/// Registra los adapters de Hive necesarios para el worker.
void _registerHiveAdapters() {
  // Drafts (10-14)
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
  // Worker logs (71)
  if (!Hive.isAdapterRegistered(71)) {
    Hive.registerAdapter(LogEntryAdapter());
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// REPORT UPLOAD TASK
// ══════════════════════════════════════════════════════════════════════════════

/// Procesa la tarea de upload de reportes y colas modulares.
Future<bool> _processReportUploadTask(
  LoggerPort logger,
  Box<dynamic>? configBox,
) async {
  try {
    logger.info('Processing report upload task');

    // 1. Armar el cliente de Supabase (necesario para todos los processors).
    // No usa la red ni toca la autenticación: el worker usa el token de acceso
    // vigente que la app dejó en su última renovación y nunca renueva la
    // sesión (D-11).
    final initResult = await WorkerSupabaseClient.initialize();
    if (initResult is WorkerInitFailure) {
      switch (initResult.reason) {
        case WorkerInitFailureReason.noCredentials:
          // Sin credenciales: el usuario cerró sesión. Nada que reintentar.
          logger.info(
            'No credentials found - user must log in, skipping retry',
          );
          return true; // Cortar retry automático de Workmanager
        case WorkerInitFailureReason.accessTokenExpired:
          // Reintentar con el mismo token vencido no sirve: lo pendiente
          // espera a que se abra la app, que lo renueva y pide la subida.
          logger.info(
            'Access token expired - not uploading, waiting for the app to open',
          );
          return true;
        case WorkerInitFailureReason.credentialsUnreadable:
          logger.warn('Could not read credentials - will retry later');
          return false;
      }
    }
    final supabase = (initResult as WorkerInitSuccess).client;
    logger.info('Worker client ready (app access token)');

    // 2. Crear orchestrator con todos los processors modulares
    final imageUploadRepository = SignedUploadImageRepository(
      edgeFunctions: EdgeFunctionsService(supabase: supabase),
    );
    final orchestrator = QueueOrchestrator(logger: logger);

    orchestrator.registerAll([
      ReportProcessor(
        supabase: supabase,
        imageUploadRepository: imageUploadRepository,
        logger: logger,
      ),
      // Los productos agregados ya no se registran acá: salen por el motor
      // nuevo (SYNC-25, mobile#33), en la misma versión que dejó de escribirse
      // su cola vieja. Registrarlo otra vez los enviaría por dos vías.
      // Las visitas tampoco: salen por el motor nuevo (SYNC-24, mobile#34), en
      // la misma versión que dejó de escribirse `visita_queue_box`.
      StockUsageProcessor(supabase: supabase, logger: logger),
      NotificationProcessor(supabase: supabase, logger: logger),
    ]);

    await orchestrator.initialize();

    // 3. Verificar si hay items pendientes en CUALQUIER cola
    final hasPending = await orchestrator.hasAnyPending();

    if (!hasPending) {
      logger.info('No pending items in any queue');
      await orchestrator.dispose();
      _recordSuccessfulRun(configBox);
      return true;
    }

    // 4. Inicializar notificaciones
    await WorkerNotificationService.initialize();
    await WorkerNotificationService.showProgress(
      state: QueueNotificationState.waitingConnection,
    );

    // 5. Esperar conexión
    final hasConnection = await ConnectivityWaiter().waitForConnection(
      timeout: const Duration(minutes: 5),
    );

    if (!hasConnection) {
      logger.warn('No connection after timeout, will retry later');
      await WorkerNotificationService.showProgress(
        state: QueueNotificationState.noConnection,
      );
      await orchestrator.dispose();
      return false;
    }

    // 6. Procesar TODAS las colas con orchestrator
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

    // 7. Notificación final
    if (successCount > 0 || failedCount > 0) {
      await WorkerNotificationService.showResult(
        successCount: successCount,
        failedCount: failedCount,
      );
    } else {
      await WorkerNotificationService.cancelProgress();
    }

    // 8. Cerrar recursos
    await orchestrator.dispose();

    logger.info('Upload complete', ctx: {
      'success_count': successCount,
      'failed_count': failedCount,
    });

    _recordSuccessfulRun(configBox);
    return true;
  } catch (e, st) {
    logger.error(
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

/// Marca el timestamp del ultimo run exitoso del worker en la box de config.
/// El diagnostico lo lee para distinguir "worker nunca corrio" vs "worker
/// corrio pero hay items que no se pudieron procesar".
void _recordSuccessfulRun(Box<dynamic>? configBox) {
  if (configBox == null || !configBox.isOpen) return;
  try {
    configBox.put(
      kLastSuccessfulWorkerRunAtKey,
      DateTime.now().toIso8601String(),
    );
  } catch (_) {
    // No critico
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// DRAFT CLEANUP TASK
// ══════════════════════════════════════════════════════════════════════════════

/// Procesa la tarea de limpieza de drafts.
Future<bool> _processDraftCleanupTask(LoggerPort logger) async {
  try {
    logger.info('Processing draft cleanup task');

    final draftsBox = await openDraftsBoxForCleanup();
    // Un borrador enviado solo se limpia si su reporte ya llegó al servidor:
    // hace falta mirar la cola y los mapeos (D-12).
    final queueBox =
        await Hive.openBox<ReportQueueItem>(HiveBoxes.reportQueue);
    final mappingsBox = await Hive.openBox<dynamic>(HiveBoxes.mappings);

    final deletedCount = await cleanupOldDrafts(
      draftsBox: draftsBox,
      queueBox: queueBox,
      mappingsBox: mappingsBox,
      logger: logger,
    );

    logger.info('Draft cleanup complete', ctx: {'deleted_count': deletedCount});

    await draftsBox.close();
    return true;
  } catch (e) {
    logger.error('Error cleaning drafts', exception: e);
    return false;
  }
}
