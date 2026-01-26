// lib/infra/sync/background_sync_service.dart
//
// Servicio de sincronización en background usando Workmanager.
// ÚNICO procesador de la cola de uploads - evita race conditions.

import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/constants/workmanager_ids.dart';
import '../../domain/repositories/queue_repository.dart' as domain;
import '../logging/logger_port.dart';
import '../logging/worker_logger.dart';
import '../network/connectivity_service.dart';
import '../storage/adapters/adapters.dart';
import '../storage/hive_config.dart';
import '../storage/worker_supabase_client.dart';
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
}

// ══════════════════════════════════════════════════════════════════════════════
// REPORT UPLOAD TASK
// ══════════════════════════════════════════════════════════════════════════════

/// Procesa la tarea de upload de reportes.
/// 
/// Usa ImageUploader para el manejo inteligente de imágenes con
/// clasificación de errores (transitorios vs permanentes).
Future<bool> _processReportUploadTask() async {
  try {
    _workerLogger.info('Processing report upload task');

    // 1. Abrir queue box y verificar si hay pendientes
    final queueBox = await Hive.openBox<QueueItemModel>(HiveBoxes.queue);
    final pendingItems = _getPendingItems(queueBox);

    _workerLogger.info('Found pending items', ctx: {'count': pendingItems.length});

    if (pendingItems.isEmpty) {
      await queueBox.close();
      return true;
    }

    // 2. Inicializar notificaciones
    await _WorkerNotifications.initialize();
    await _WorkerNotifications.showWaitingConnection(pendingItems.length);

    // 3. Esperar conexión con backoff inteligente
    final hasConnection = await ConnectivityWaiter().waitForConnection(
      timeout: const Duration(minutes: 5),
    );

    if (!hasConnection) {
      _workerLogger.warn('No connection after timeout, will retry later');
      await _WorkerNotifications.cancel();
      await queueBox.close();
      return false; // WorkManager reintentará
    }

    // 4. Inicializar Supabase
    final supabase = await WorkerSupabaseClient.initialize();
    if (supabase == null) {
      _workerLogger.info('Could not authenticate - skipping upload');
      await _WorkerNotifications.cancel();
      await queueBox.close();
      return true; // No es error, simplemente no hay auth
    }

    _workerLogger.info('Authenticated successfully');

    // 5. Abrir boxes adicionales
    final mappingsBox = await Hive.openBox<dynamic>(HiveBoxes.mappings);

    // 6. Procesar items
    await _WorkerNotifications.showUploading(0, pendingItems.length);

    var successCount = 0;
    var failedCount = 0;
    final completedIds = <String>[];
    final skippedImages = <SkippedImage>[];

    for (var i = 0; i < pendingItems.length; i++) {
      final item = pendingItems[i];

      await _WorkerNotifications.showUploading(i + 1, pendingItems.length);

      final result = await _processItem(
        item: item,
        queueBox: queueBox,
        mappingsBox: mappingsBox,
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

        case _UploadRetryLater(:final reason):
          _workerLogger.debug('Will retry later', ctx: {
            'local_id': item.localId,
            'reason': reason,
          });

        case _UploadPermanentFailure(:final reason):
          failedCount++;
          _workerLogger.warn('Permanent failure', ctx: {
            'local_id': item.localId,
            'reason': reason,
          });
      }
    }

    // 7. Eliminar items completados de la cola
    for (final id in completedIds) {
      await queueBox.delete(id);
    }

    // 8. Notificación final
    if (successCount > 0 && failedCount == 0) {
      await _WorkerNotifications.showSuccess(successCount);
    } else if (failedCount > 0) {
      await _WorkerNotifications.showError(
        failedCount: failedCount,
        message: '$failedCount reportes fallaron',
      );
    } else {
      await _WorkerNotifications.cancel();
    }

    // 9. Notificar imágenes omitidas (si hay)
    if (skippedImages.isNotEmpty) {
      _workerLogger.info('Images were skipped', ctx: {
        'count': skippedImages.length,
        'details': skippedImages.map((s) => '${s.localPath}: ${s.reason}').toList(),
      });
    }

    // 10. Cerrar recursos
    await queueBox.close();
    await mappingsBox.close();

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
    await _WorkerNotifications.showError(message: 'Error: $e');
    return false;
  }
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

    // 1. Subir imágenes usando ImageUploader
    final imageUploader = ImageUploader(supabase: supabase);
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
          draft.status == DraftStatus.submitted) {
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
// WORKER NOTIFICATIONS
// ══════════════════════════════════════════════════════════════════════════════

/// Notificaciones del worker (funciona desde isolate).
class _WorkerNotifications {
  static FlutterLocalNotificationsPlugin? _plugin;
  static bool _initialized = false;

  static const _notificationId = 100;
  static const _channelId = 'gpg_upload_channel';
  static const _channelName = 'Subida de Reportes';
  static const _channelDesc = 'Estado de subida de reportes';

  static Future<void> initialize() async {
    if (_initialized) return;

    _plugin = FlutterLocalNotificationsPlugin();

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _plugin!.initialize(initSettings);

    // Crear canal en Android
    if (Platform.isAndroid) {
      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDesc,
        importance: Importance.low,
        showBadge: false,
      );

      await _plugin!
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);
    }

    _initialized = true;
  }

  static Future<void> showWaitingConnection(int pendingCount) async {
    await _show(
      title: 'Esperando conexión',
      body: pendingCount == 1
          ? '1 reporte pendiente de subir'
          : '$pendingCount reportes pendientes de subir',
      ongoing: true,
      importance: Importance.low,
    );
  }

  static Future<void> showUploading(int current, int total) async {
    await _show(
      title: 'Subiendo reportes',
      body: '$current de $total',
      ongoing: true,
      showProgress: true,
      progress: current,
      maxProgress: total,
      importance: Importance.low,
    );
  }

  static Future<void> showSuccess(int count) async {
    await _show(
      title: 'Reportes subidos correctamente',
      body: count == 1 ? '1 reporte enviado' : '$count reportes enviados',
      ongoing: false,
      importance: Importance.defaultImportance,
    );

    // Auto-cancelar después de 5 segundos
    Future.delayed(const Duration(seconds: 5), cancel);
  }

  static Future<void> showError({
    int failedCount = 1,
    String? message,
  }) async {
    await _show(
      title: 'Error al subir reportes',
      body: message ??
          (failedCount == 1
              ? '1 reporte falló'
              : '$failedCount reportes fallaron'),
      ongoing: false,
      importance: Importance.high,
    );
  }

  static Future<void> cancel() async {
    await _plugin?.cancel(_notificationId);
  }

  static Future<void> _show({
    required String title,
    required String body,
    required bool ongoing,
    Importance importance = Importance.low,
    bool showProgress = false,
    int progress = 0,
    int maxProgress = 100,
  }) async {
    if (!_initialized || _plugin == null) return;

    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: importance,
      priority: importance == Importance.high ? Priority.high : Priority.low,
      ongoing: ongoing,
      autoCancel: !ongoing,
      showProgress: showProgress,
      maxProgress: maxProgress,
      progress: progress,
      onlyAlertOnce: true,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: importance == Importance.high,
      presentBadge: false,
      presentSound: importance == Importance.high,
    );

    await _plugin!.show(
      _notificationId,
      title,
      body,
      NotificationDetails(android: androidDetails, iOS: iosDetails),
    );
  }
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
