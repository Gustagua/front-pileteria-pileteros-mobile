import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/constants/workmanager_ids.dart';
import '../../data/datasources/impl/queue_local_datasource_impl.dart';
import '../../domain/repositories/queue_repository.dart' as domain;
import '../../infra/storage/adapters/adapters.dart';
import '../../infra/storage/hive_config.dart';
import '../../infra/storage/worker_supabase_client.dart';
import '../logging/logger_port.dart';
import '../network/connectivity_service.dart';

/// Configuración de sincronización en background.
class BackgroundSyncConfig {
  const BackgroundSyncConfig({
    this.syncIntervalMinutes = 15, // Reducido de 30 a 15 para mejor responsividad
    this.initialDelaySeconds = 30, // Reducido de 60 a 30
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

      // 1. Inicializar Hive para este isolate
      await Hive.initFlutter();
      
      // Registrar adapters necesarios
      _registerHiveAdapters();

      // 2. Procesar según el tipo de tarea
      switch (taskName) {
        case WorkmanagerIds.reportUploadTask:
          return await _processReportUploadTask(inputData ?? {});
        case WorkmanagerIds.catalogSyncTask:
          // TODO: Implementar catalog sync task
          return true;
        case WorkmanagerIds.draftCleanupTask:
          return await _processDraftCleanupTask();
        default:
          // Tareas con sufijo _immediate son uploads inmediatos
          if (taskName.startsWith(WorkmanagerIds.reportUploadTask)) {
            return await _processReportUploadTask(inputData ?? {});
          }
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
      // Cerrar Hive y auth al terminar
      await WorkerSupabaseClient.close();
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
/// Lee los datos del PAYLOAD serializado, NO del draftsBox.
Future<bool> _processReportUploadTask(Map<String, dynamic> inputData) async {
  try {
    // ignore: avoid_print
    print('[GPG/Worker] Processing report upload task');

    // OPTIMIZACIÓN: Verificar primero si hay items pendientes
    // antes de inicializar auth y otros recursos pesados
    // IMPORTANTE: Usar HiveBoxes.queue para evitar inconsistencia de nombres
    final queueBox = await Hive.openBox<QueueItemModel>(HiveBoxes.queue);
    final pendingCount = queueBox.values.where(
      (item) => item.status == QueueItemStatus.pending || 
                item.status == QueueItemStatus.retrying,
    ).length;
    
    // ignore: avoid_print
    print('[GPG/Worker] Pending items count: $pendingCount');
    
    if (pendingCount == 0) {
      // ignore: avoid_print
      print('[GPG/Worker] No pending items - exiting early');
      await queueBox.close();
      return true;
    }
    
    // ignore: avoid_print
    print('[GPG/Worker] Found $pendingCount pending items, proceeding with upload');

    // Inicializar notificaciones
    await _initWorkerNotifications();
    await _showUploadingNotification(0, pendingCount);

    // 1. Inicializar auth para el worker (solo si hay pendientes)
    final supabase = await WorkerSupabaseClient.initialize();
    if (supabase == null) {
      // ignore: avoid_print
      print('[GPG/Worker] No se pudo autenticar - saltando upload');
      await _cancelNotification();
      await queueBox.close();
      return true; // No es error, simplemente no hay auth
    }

    // ignore: avoid_print
    print('[GPG/Worker] Autenticado exitosamente');

    // 2. Abrir box de mappings (NO necesitamos draftsBox - todo está en el payload)
    final mappingsBox = await Hive.openBox<dynamic>(HiveBoxes.mappings);

    // 3. Crear datasource
    final queueDataSource = QueueLocalDataSourceImpl(queueBox: queueBox);

    // 4. Obtener items pendientes - estos YA tienen el payload serializado
    // Ordenar por fecha de creación para procesar FIFO
    final pendingModels = queueBox.values
        .where((m) => 
          m.status == QueueItemStatus.pending || 
          (m.status == QueueItemStatus.retrying && m.isReady))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    // ignore: avoid_print
    print('[GPG/Worker] Found ${pendingModels.length} pending items');

    var successCount = 0;
    var errorCount = 0;
    var processedCount = 0;

    // 5. Procesar cada item LEYENDO DEL PAYLOAD
    for (final model in pendingModels) {
      try {
        // Actualizar notificación de progreso
        processedCount++;
        await _showUploadingNotification(processedCount, pendingModels.length);
        
        // ignore: avoid_print
        print('[GPG/Worker] Processing item: ${model.id}');

        // LEER DEL PAYLOAD, NO DEL DRAFT
        if (model.payload.isEmpty) {
          // ignore: avoid_print
          print('[GPG/Worker] ERROR: Payload vacío para item ${model.id}');
          await queueDataSource.deleteQueueItem(model.id);
          continue;
        }

        final payload = domain.ReportUploadPayload.deserialize(model.payload);
        
        // DEBUG: Log del payload
        // ignore: avoid_print
        print('[GPG/Worker] Payload loaded: ${payload.localId}');
        print('[GPG/Worker] Payload mediciones: ${payload.mediciones.length}');
        print('[GPG/Worker] Payload tareas: ${payload.tareas.length}');
        print('[GPG/Worker] Payload productos: ${payload.productos.length}');
        for (final m in payload.mediciones) {
          print('[GPG/Worker]   medicion: tipo=${m.medicionTipoId}, valor=${m.valorNumerico}');
        }

        // Subir imágenes primero (esto es lo único que no puede ir en la transacción)
        final uploadedImageUrls = <String>[];
        for (var i = 0; i < payload.fotosPaths.length; i++) {
          final localPath = payload.fotosPaths[i];
          final file = File(localPath);
          
          if (!file.existsSync()) {
            // ignore: avoid_print
            print('[GPG/Worker] Image file not found: $localPath');
            continue;
          }

          try {
            final timestamp = DateTime.now().millisecondsSinceEpoch;
            final extension = localPath.split('.').last.toLowerCase();
            final remotePath = 'reportes/${model.localId}/${timestamp}_$i.$extension';

            await supabase.storage.from('reportes').upload(
              remotePath,
              file,
            );

            final publicUrl = supabase.storage
                .from('reportes')
                .getPublicUrl(remotePath);

            uploadedImageUrls.add(publicUrl);
            // ignore: avoid_print
            print('[GPG/Worker] Image uploaded: $remotePath');
          } catch (e) {
            // ignore: avoid_print
            print('[GPG/Worker] Error uploading image: $e');
            // Continuar sin la imagen - no es crítico
          }
        }

        // ====================================================================
        // SUBIDA ATÓMICA: Usar RPC para insertar todo en una transacción
        // ====================================================================
        final rpcPayload = _buildRpcPayloadFromPayload(payload, uploadedImageUrls);
        
        // ignore: avoid_print
        print('[GPG/Worker] Calling submit_reporte RPC...');
        
        final result = await supabase
            .schema('pileteria')
            .rpc('submit_reporte', params: rpcPayload);

        final response = result as Map<String, dynamic>;
        
        if (response['success'] != true) {
          throw Exception('RPC returned success=false: $response');
        }

        final remoteId = response['reporte_id'] as int;
        final alreadyExists = response['already_exists'] as bool? ?? false;

        if (alreadyExists) {
          // ignore: avoid_print
          print('[GPG/Worker] Report already exists with id: $remoteId');
        } else {
          // ignore: avoid_print
          print('[GPG/Worker] Report created with id: $remoteId');
          print('[GPG/Worker] - mediciones: ${response['mediciones_count']}');
          print('[GPG/Worker] - tareas: ${response['tareas_count']}');
          print('[GPG/Worker] - items: ${response['items_count']}');
          print('[GPG/Worker] - imagenes: ${response['imagenes_count']}');
        }

        // Guardar mapeo local -> remoto
        await mappingsBox.put('report_${model.localId}', remoteId.toString());

        // Marcar como completado
        await queueDataSource.updateStatus(model.id, domain.QueueItemStatus.completed);

        // NOTA: Ya NO actualizamos el draft desde aquí para evitar race conditions.
        // El draft se marca como submitted por el main isolate cuando observa
        // que el item de la cola está completado.
        //
        // En el próximo refactor podemos implementar:
        // 1. Un mecanismo de notificación (event bus) para que el main isolate
        //    actualice el draft cuando el worker complete
        // 2. Shared preferences o archivo de lock para coordinar
        // 3. El main isolate escucha cambios en queueBox y actualiza drafts

        successCount++;
        // ignore: avoid_print
        print('[GPG/Worker] Item processed successfully');
      } catch (e) {
        errorCount++;
        // ignore: avoid_print
        print('[GPG/Worker] Error processing item: $e');

        // Incrementar contador de reintentos
        await queueDataSource.incrementAttemptCount(model.id);

        // Si excedió reintentos, marcar como fallido
        if (model.retryCount >= 5) {
          await queueDataSource.updateStatus(
            model.id,
            domain.QueueItemStatus.failed,
            errorMessage: e.toString(),
          );
        }
      }
    }

    // 6. Cerrar recursos (nota: draftsBox ya no se abre)
    await queueBox.close();
    await mappingsBox.close();
    await WorkerSupabaseClient.close();

    // 7. Mostrar notificación final
    if (successCount > 0) {
      await _showSuccessNotification(successCount);
    } else if (errorCount > 0) {
      await _showErrorNotification('$errorCount reportes fallaron');
    } else {
      await _cancelNotification();
    }

    // ignore: avoid_print
    print('[GPG/Worker] Upload complete: $successCount success, $errorCount errors');

    return true;
  } catch (e) {
    // ignore: avoid_print
    print('[GPG/Worker] Error processing upload: $e');
    await _showErrorNotification('Error: $e');
    await WorkerSupabaseClient.close();
    return false;
  }
}

/// Construye el payload para la función RPC submit_reporte desde ReportUploadPayload.
///
/// NOTA: La RPC ya no usa campos desnormalizados (reactivo_ph, etc).
/// Solo usa el array de mediciones que se almacena en reporte_mediciones.
Map<String, dynamic> _buildRpcPayloadFromPayload(
  domain.ReportUploadPayload payload,
  List<String> imageUrls,
) {
  // Construir arrays para la RPC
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

  final imagenesArray = imageUrls.map((url) => {
    'url': url,
  }).toList();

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

/// Procesa la tarea de limpieza de drafts.
Future<bool> _processDraftCleanupTask() async {
  try {
    // ignore: avoid_print
    print('[GPG/Worker] Processing draft cleanup task');

    // IMPORTANTE: Usar HiveBoxes.drafts para consistencia
    final draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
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

// ══════════════════════════════════════════════════════════════════════════════
// NOTIFICACIONES DEL WORKER
// ══════════════════════════════════════════════════════════════════════════════

FlutterLocalNotificationsPlugin? _notificationsPlugin;
const _notificationChannelId = 'gpg_upload_channel';
const _notificationChannelName = 'Subida de Reportes';
const _notificationId = 100;

/// Inicializa el plugin de notificaciones en el worker isolate.
Future<void> _initWorkerNotifications() async {
  if (_notificationsPlugin != null) return;
  
  _notificationsPlugin = FlutterLocalNotificationsPlugin();
  
  const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
  const initSettings = InitializationSettings(android: androidSettings);
  
  await _notificationsPlugin!.initialize(initSettings);
  
  // Crear canal en Android
  if (Platform.isAndroid) {
    const channel = AndroidNotificationChannel(
      _notificationChannelId,
      _notificationChannelName,
      description: 'Estado de subida de reportes',
      importance: Importance.low,
      showBadge: false,
    );
    
    await _notificationsPlugin!
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
  }
}

/// Muestra notificación de progreso de subida.
Future<void> _showUploadingNotification(int current, int total) async {
  if (_notificationsPlugin == null) return;
  
  final androidDetails = AndroidNotificationDetails(
    _notificationChannelId,
    _notificationChannelName,
    channelDescription: 'Estado de subida de reportes',
    importance: Importance.low,
    priority: Priority.low,
    ongoing: true,
    showProgress: true,
    maxProgress: total,
    progress: current,
    onlyAlertOnce: true,
  );
  
  await _notificationsPlugin!.show(
    _notificationId,
    'Subiendo reportes',
    '$current de $total',
    NotificationDetails(android: androidDetails),
  );
}

/// Muestra notificación de éxito.
Future<void> _showSuccessNotification(int count) async {
  if (_notificationsPlugin == null) return;
  
  const androidDetails = AndroidNotificationDetails(
    _notificationChannelId,
    _notificationChannelName,
    channelDescription: 'Estado de subida de reportes',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
    ongoing: false,
  );
  
  await _notificationsPlugin!.show(
    _notificationId,
    'Reportes subidos',
    count == 1 ? '1 reporte enviado correctamente' : '$count reportes enviados correctamente',
    const NotificationDetails(android: androidDetails),
  );
}

/// Muestra notificación de error.
Future<void> _showErrorNotification(String message) async {
  if (_notificationsPlugin == null) return;
  
  const androidDetails = AndroidNotificationDetails(
    _notificationChannelId,
    _notificationChannelName,
    channelDescription: 'Estado de subida de reportes',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
    ongoing: false,
  );
  
  await _notificationsPlugin!.show(
    _notificationId,
    'Error al subir reportes',
    message,
    const NotificationDetails(android: androidDetails),
  );
}

/// Cancela la notificación.
Future<void> _cancelNotification() async {
  await _notificationsPlugin?.cancel(_notificationId);
}
