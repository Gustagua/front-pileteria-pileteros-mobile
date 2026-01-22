import 'dart:async';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/constants/workmanager_ids.dart';
import '../../data/datasources/impl/queue_local_datasource_impl.dart';
import '../../domain/repositories/queue_repository.dart' as domain;
import '../../infra/storage/adapters/adapters.dart';
import '../logging/logger_port.dart';
import '../network/connectivity_service.dart';

/// Configuración de sincronización en background.
class BackgroundSyncConfig {
  const BackgroundSyncConfig({
    this.syncIntervalMinutes = 30,
    this.initialDelaySeconds = 60,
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

  /// Programa la sincronización periódica.
  Future<void> schedulePeriodicSync() async {
    if (!_isInitialized) {
      await initialize();
    }

    _logger.info('Scheduling periodic sync', ctx: {
      'interval_minutes': config.syncIntervalMinutes,
    });

    await Workmanager().registerPeriodicTask(
      taskName,
      taskName,
      frequency: Duration(minutes: config.syncIntervalMinutes),
      initialDelay: Duration(seconds: config.initialDelaySeconds),
      constraints: Constraints(
        networkType: config.requiresNetwork
            ? NetworkType.connected
            : NetworkType.notRequired,
        requiresCharging: config.requiresCharging,
        requiresDeviceIdle: config.requiresDeviceIdle,
      ),
      tag: taskTag,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.replace,
    );

    _logger.info('Periodic sync scheduled');
  }

  /// Programa una sincronización única inmediata.
  Future<void> scheduleImmediateSync() async {
    if (!_isInitialized) {
      await initialize();
    }

    if (!_connectivityService.isOnline) {
      _logger.warn('Cannot schedule immediate sync: offline');
      return;
    }

    _logger.info('Scheduling immediate sync');

    await Workmanager().registerOneOffTask(
      '${taskName}_immediate_${DateTime.now().millisecondsSinceEpoch}',
      taskName,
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

/// Callback dispatcher para Workmanager.
///
/// Esta función debe ser top-level (no puede ser método de instancia).
/// Se ejecuta en un isolate separado, por lo que debemos reinicializar
/// todas las dependencias.
@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    // Este código se ejecuta en un isolate separado.
    // Necesitamos re-inicializar las dependencias aquí.

    try {
      // Log inicio (usamos print porque no tenemos logger)
      // ignore: avoid_print
      print('[GPG/Worker] Starting task: $taskName');

      // 1. Verificar que tenemos datos necesarios
      if (inputData == null) {
        // ignore: avoid_print
        print('[GPG/Worker] No input data, skipping');
        return true;
      }

      // 2. Inicializar Hive para este isolate
      await Hive.initFlutter();
      
      // Registrar adapters necesarios
      _registerHiveAdapters();

      // 3. Procesar según el tipo de tarea
      switch (taskName) {
        case WorkmanagerIds.reportUploadTask:
          return await _processReportUploadTask(inputData);
        case WorkmanagerIds.catalogSyncTask:
          // TODO: Implementar catalog sync task
          return true;
        case WorkmanagerIds.draftCleanupTask:
          return await _processDraftCleanupTask();
        default:
          // ignore: avoid_print
          print('[GPG/Worker] Unknown task: $taskName');
          return true;
      }
    } catch (e, st) {
      // ignore: avoid_print
      print('[GPG/Worker] Error in task $taskName: $e');
      // ignore: avoid_print
      print('[GPG/Worker] Stack trace: $st');
      return false;
    } finally {
      // Cerrar Hive al terminar
      await Hive.close();
    }
  });
}

/// Registra los adapters de Hive necesarios para el worker.
void _registerHiveAdapters() {
  // Solo registrar si no están ya registrados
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
}

/// Procesa la tarea de upload de reportes.
Future<bool> _processReportUploadTask(Map<String, dynamic> inputData) async {
  try {
    // ignore: avoid_print
    print('[GPG/Worker] Processing report upload task');

    // Abrir boxes necesarios
    final queueBox = await Hive.openBox<QueueItemModel>('queue');
    final draftsBox = await Hive.openBox<ReportDraftModel>('drafts');
    final mappingsBox = await Hive.openBox<dynamic>('mappings');

    // Crear datasources
    final queueDataSource = QueueLocalDataSourceImpl(queueBox: queueBox);
    // ReportLocalDataSource se usará cuando implementemos upload real
    // final reportLocalDataSource = ReportLocalDataSourceImpl(
    //   draftsBox: draftsBox,
    //   mappingsBox: mappingsBox,
    // );

    // Crear repositorios con placeholder para remote (no podemos usarlo sin auth)
    // Por ahora solo verificamos que hay items pendientes
    final pendingItems = await queueDataSource.getItemsByStatus(
      domain.QueueItemStatus.pending,
    );

    // ignore: avoid_print
    print('[GPG/Worker] Found ${pendingItems.length} pending items');

    // TODO: Implementar upload real cuando tengamos auth en background
    // Por ahora solo retornamos success si no hay errores
    // El upload real se hace cuando la app está en foreground

    // Cerrar boxes
    await queueBox.close();
    await draftsBox.close();
    await mappingsBox.close();

    return true;
  } catch (e) {
    // ignore: avoid_print
    print('[GPG/Worker] Error processing upload: $e');
    return false;
  }
}

/// Procesa la tarea de limpieza de drafts.
Future<bool> _processDraftCleanupTask() async {
  try {
    // ignore: avoid_print
    print('[GPG/Worker] Processing draft cleanup task');

    final draftsBox = await Hive.openBox<ReportDraftModel>('drafts');
    final now = DateTime.now();
    var deletedCount = 0;

    // Iterar sobre todos los drafts
    final keysToDelete = <dynamic>[];
    for (final key in draftsBox.keys) {
      final draft = draftsBox.get(key);
      if (draft == null) continue;

      // Limpiar drafts submitted (ya procesados)
      if (draft.status == DraftStatus.submitted) {
        keysToDelete.add(key);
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

    // Eliminar en batch
    for (final key in keysToDelete) {
      await draftsBox.delete(key);
      deletedCount++;
    }

    // ignore: avoid_print
    print('[GPG/Worker] Cleaned up $deletedCount drafts');

    await draftsBox.close();
    return true;
  } catch (e) {
    // ignore: avoid_print
    print('[GPG/Worker] Error cleaning drafts: $e');
    return false;
  }
}
