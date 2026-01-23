import 'dart:async';
import 'dart:io';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/constants/workmanager_ids.dart';
import '../../data/datasources/impl/queue_local_datasource_impl.dart';
import '../../domain/repositories/queue_repository.dart' as domain;
import '../../infra/storage/adapters/adapters.dart';
import '../../infra/storage/worker_auth_storage.dart';
import '../../infra/storage/worker_supabase_client.dart';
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
Future<bool> _processReportUploadTask(Map<String, dynamic> inputData) async {
  try {
    // ignore: avoid_print
    print('[GPG/Worker] Processing report upload task');

    // 1. Inicializar auth para el worker
    final supabase = await WorkerSupabaseClient.initialize();
    if (supabase == null) {
      // ignore: avoid_print
      print('[GPG/Worker] No se pudo autenticar - saltando upload');
      return true; // No es error, simplemente no hay auth
    }

    // ignore: avoid_print
    print('[GPG/Worker] Autenticado exitosamente');

    // 2. Abrir boxes necesarios
    final queueBox = await Hive.openBox<QueueItemModel>('queue');
    final draftsBox = await Hive.openBox<ReportDraftModel>('drafts');
    final mappingsBox = await Hive.openBox<dynamic>('mappings');

    // 3. Crear datasource
    final queueDataSource = QueueLocalDataSourceImpl(queueBox: queueBox);

    // 4. Obtener items pendientes
    final pendingItems = await queueDataSource.getItemsByStatus(
      domain.QueueItemStatus.pending,
    );

    // ignore: avoid_print
    print('[GPG/Worker] Found ${pendingItems.length} pending items');

    var successCount = 0;
    var errorCount = 0;

    // 5. Procesar cada item
    for (final item in pendingItems) {
      try {
        // ignore: avoid_print
        print('[GPG/Worker] Processing item: ${item.id}');

        // Obtener el draft
        final draft = draftsBox.get(item.reporteId);
        if (draft == null) {
          // ignore: avoid_print
          print('[GPG/Worker] Draft not found, removing from queue');
          await queueDataSource.deleteQueueItem(item.id);
          continue;
        }

        // Subir imágenes primero
        final uploadedImageUrls = <String>[];
        for (var i = 0; i < draft.imagePaths.length; i++) {
          final localPath = draft.imagePaths[i];
          final file = File(localPath);
          
          if (!file.existsSync()) {
            // ignore: avoid_print
            print('[GPG/Worker] Image file not found: $localPath');
            continue;
          }

          try {
            final timestamp = DateTime.now().millisecondsSinceEpoch;
            final extension = localPath.split('.').last.toLowerCase();
            final remotePath = 'reportes/${item.reporteId}/${timestamp}_$i.$extension';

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
          }
        }

        // Preparar payload del reporte
        final payload = _buildReportPayload(draft, uploadedImageUrls);

        // Verificar idempotencia primero
        final existing = await supabase
            .schema('pileteria')
            .from('reportes')
            .select('idreporte')
            .eq('client_local_id', item.reporteId)
            .maybeSingle();

        int remoteId;
        if (existing != null) {
          // Ya existe, usar ID existente
          remoteId = existing['idreporte'] as int;
          // ignore: avoid_print
          print('[GPG/Worker] Report already exists with id: $remoteId');
        } else {
          // Insertar nuevo
          final inserted = await supabase
              .schema('pileteria')
              .from('reportes')
              .insert(payload)
              .select('idreporte')
              .single();

          remoteId = inserted['idreporte'] as int;
          // ignore: avoid_print
          print('[GPG/Worker] Report created with id: $remoteId');

          // Insertar mediciones
          await _insertMediciones(supabase, remoteId, draft);

          // Insertar tareas
          await _insertTareas(supabase, remoteId, draft);

          // Insertar items/productos
          await _insertItems(supabase, remoteId, draft);

          // Insertar imágenes
          await _insertImagenes(supabase, remoteId, uploadedImageUrls);
        }

        // Guardar mapeo local -> remoto
        await mappingsBox.put('report_${item.reporteId}', remoteId.toString());

        // Marcar como completado
        await queueDataSource.updateStatus(item.id, domain.QueueItemStatus.completed);

        // Actualizar draft como submitted
        final updatedDraft = draft.copyWith(status: DraftStatus.submitted);
        await draftsBox.put(item.reporteId, updatedDraft);

        successCount++;
        // ignore: avoid_print
        print('[GPG/Worker] Item processed successfully');
      } catch (e) {
        errorCount++;
        // ignore: avoid_print
        print('[GPG/Worker] Error processing item: $e');

        // Incrementar contador de reintentos
        await queueDataSource.incrementAttemptCount(item.id);

        // Si excedió reintentos, marcar como fallido
        if (item.attemptCount >= 5) {
          await queueDataSource.updateStatus(
            item.id,
            domain.QueueItemStatus.failed,
            errorMessage: e.toString(),
          );
        }
      }
    }

    // 6. Cerrar recursos
    await queueBox.close();
    await draftsBox.close();
    await mappingsBox.close();
    await WorkerSupabaseClient.close();

    // ignore: avoid_print
    print('[GPG/Worker] Upload complete: $successCount success, $errorCount errors');

    return true;
  } catch (e) {
    // ignore: avoid_print
    print('[GPG/Worker] Error processing upload: $e');
    await WorkerSupabaseClient.close();
    return false;
  }
}

/// Construye el payload para insertar el reporte.
Map<String, dynamic> _buildReportPayload(
  ReportDraftModel draft,
  List<String> imageUrls,
) {
  // Buscar mediciones específicas
  double? reactivoPh;
  double? reactivoCloro;
  double? salPpm;
  double? temperatura;
  int? porcentajeProduccion;
  String? estadoPiscina;

  for (final medicion in draft.mediciones) {
    switch (medicion.medicionTipoId) {
      case 1: // pH
        reactivoPh = medicion.valorDecimal;
        break;
      case 2: // Cloro
        reactivoCloro = medicion.valorDecimal;
        break;
      case 3: // Sal
        salPpm = medicion.valorDecimal;
        break;
      case 4: // Temperatura
        temperatura = medicion.valorDecimal;
        break;
      case 5: // Producción
        porcentajeProduccion = medicion.valorInt;
        break;
      case 6: // Estado piscina
        estadoPiscina = medicion.valorString;
        break;
    }
  }

  return {
    'piscina_id': draft.piletaId,
    'piletero_id': draft.pileteroId,
    'estado': 'enviado',
    'reactivo_ph': reactivoPh,
    'reactivo_cloro': reactivoCloro,
    'sal_ppm': salPpm,
    'temperatura': temperatura,
    'porcentaje_produccion': porcentajeProduccion,
    'estado_piscina': estadoPiscina,
    'observaciones': draft.observaciones,
    'realizado_en': draft.createdAt.toIso8601String(),
    'client_local_id': draft.localId,
  };
}

/// Inserta las mediciones del reporte.
Future<void> _insertMediciones(
  dynamic supabase,
  int reporteId,
  ReportDraftModel draft,
) async {
  if (draft.mediciones.isEmpty) return;

  final medicionesPayload = draft.mediciones.map((m) => {
    'reporte_id': reporteId,
    'medicion_tipo_id': m.medicionTipoId,
    'valor_decimal': m.valorDecimal,
    'valor_int': m.valorInt,
    'valor_string': m.valorString,
  }).toList();

  await supabase
      .schema('pileteria')
      .from('reporte_mediciones')
      .insert(medicionesPayload);
}

/// Inserta las tareas del reporte.
Future<void> _insertTareas(
  dynamic supabase,
  int reporteId,
  ReportDraftModel draft,
) async {
  if (draft.tareas.isEmpty) return;

  final tareasPayload = draft.tareas.map((t) => {
    'reporte_id': reporteId,
    'tarea_id': t.tareaId,
    'observacion': t.observacion,
  }).toList();

  await supabase
      .schema('pileteria')
      .from('reporte_tareas')
      .insert(tareasPayload);
}

/// Inserta los items/productos del reporte.
Future<void> _insertItems(
  dynamic supabase,
  int reporteId,
  ReportDraftModel draft,
) async {
  if (draft.productos.isEmpty) return;

  final itemsPayload = draft.productos.map((p) => {
    'reporte_id': reporteId,
    'item_id': p.itemId,
    'cantidad_usada': p.cantidadUsada,
    'observacion': p.observacion,
  }).toList();

  await supabase
      .schema('pileteria')
      .from('reporte_items')
      .insert(itemsPayload);
}

/// Inserta las imágenes del reporte.
Future<void> _insertImagenes(
  dynamic supabase,
  int reporteId,
  List<String> imageUrls,
) async {
  if (imageUrls.isEmpty) return;

  final imagenesPayload = imageUrls.map((url) => {
    'reporte_id': reporteId,
    'url': url,
  }).toList();

  await supabase
      .schema('pileteria')
      .from('reporte_imagenes')
      .insert(imagenesPayload);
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
