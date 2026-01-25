// lib/infra/sync/queue_worker/upload_queue_worker.dart
//
// Worker principal que orquesta la cola de subida.
// Implementa wake/sleep basado en eventos de la box.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../storage/adapters/adapters.dart';
import '../../storage/hive_config.dart';
import '../../storage/worker_supabase_client.dart';
import 'connectivity_waiter.dart';
import 'item_processor.dart';
import 'worker_notifications.dart';
import 'worker_state.dart';

/// Worker que procesa la cola de subida de reportes.
///
/// Características:
/// - **Wake/Sleep**: Duerme cuando no hay items, despierta cuando se agrega uno.
/// - **Connectivity Wait**: Espera conexión con backoff + jitter (max 5min).
/// - **Notifications**: Muestra estado en notificaciones del sistema.
/// - **Queue Cleanup**: Elimina items de cola después de subida exitosa.
///
/// **Nota**: Los drafts se eliminan desde la UI (PoolsListView) cuando el usuario
/// completa todas las piscinas, no desde el worker. Esto mantiene la responsabilidad
/// de limpieza en la capa de presentación.
class UploadQueueWorker {
  UploadQueueWorker._();

  static UploadQueueWorker? _instance;
  static UploadQueueWorker get instance => _instance ??= UploadQueueWorker._();

  // ══════════════════════════════════════════════════════════════════════════
  // STATE
  // ══════════════════════════════════════════════════════════════════════════

  WorkerState _state = WorkerState.stopped;
  WorkerState get state => _state;

  bool _isRunning = false;
  StreamSubscription<BoxEvent>? _boxSubscription;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  Completer<void>? _wakeCompleter;
  Timer? _sleepTimer;

  // Stats de la sesión actual
  int _successCount = 0;
  int _failedCount = 0;

  // ══════════════════════════════════════════════════════════════════════════
  // START / STOP
  // ══════════════════════════════════════════════════════════════════════════

  /// Inicia el worker. Idempotente.
  Future<void> start() async {
    if (_isRunning) return;
    _isRunning = true;

    // ignore: avoid_print
    print('[UploadQueueWorker] Starting...');

    // Inicializar notificaciones
    await WorkerNotifications.instance.initialize();
    
    // Configurar callback para acciones de notificación
    WorkerNotifications.instance.onActionPressed = _handleNotificationAction;

    _resetStats();
    await _run();
  }

  /// Detiene el worker gracefully.
  Future<void> stop() async {
    if (!_isRunning) return;

    // ignore: avoid_print
    print('[UploadQueueWorker] Stopping...');

    _isRunning = false;
    _state = WorkerState.stopped;
    
    // Limpiar callback
    WorkerNotifications.instance.onActionPressed = null;

    await _boxSubscription?.cancel();
    _boxSubscription = null;

    await _connectivitySubscription?.cancel();
    _connectivitySubscription = null;

    _sleepTimer?.cancel();
    _sleepTimer = null;

    _wakeCompleter?.complete();
    _wakeCompleter = null;
    
    // Completar el retry completer si existe
    _retryCompleter?.complete();
    _retryCompleter = null;

    await WorkerNotifications.instance.cancel();
  }
  
  /// Maneja acciones de la notificación.
  void _handleNotificationAction(String actionId) {
    // ignore: avoid_print
    print('[UploadQueueWorker] Notification action: $actionId');
    
    if (actionId == NotificationActions.retryUpload) {
      // El usuario quiere reintentar - despertar el worker
      _forceRetry();
    }
  }
  
  /// Completer para forzar retry desde notificación.
  Completer<void>? _retryCompleter;
  
  /// Fuerza un reintento inmediato (desde botón de notificación).
  void _forceRetry() {
    // ignore: avoid_print
    print('[UploadQueueWorker] Force retry requested!');
    
    // Si estamos esperando conectividad pasivamente, completar el completer
    if (_retryCompleter != null && !_retryCompleter!.isCompleted) {
      _retryCompleter!.complete();
    }
    
    // Si estamos dormidos, despertar
    if (_state == WorkerState.sleeping) {
      _wake();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MAIN LOOP
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _run() async {
    while (_isRunning) {
      try {
        await _processIteration();
      } catch (e, stack) {
        // ignore: avoid_print
        print('[UploadQueueWorker] Error in iteration: $e\n$stack');
        await Future<void>.delayed(const Duration(seconds: 30));
      }
    }
  }

  Future<void> _processIteration() async {
    // ignore: avoid_print
    print('[UploadQueueWorker] Starting iteration...');
    
    final queueBox = await _openQueueBox();
    final pending = _getPendingItems(queueBox);
    
    // ignore: avoid_print
    print('[UploadQueueWorker] Queue box has ${queueBox.length} total items, ${pending.length} pending');

    if (pending.isEmpty) {
      await _goToSleep(queueBox);
      return;
    }

    // Tenemos items pendientes
    // ignore: avoid_print
    print('[UploadQueueWorker] Processing ${pending.length} pending items...');
    
    _state = WorkerState.waitingForConnection;
    await WorkerNotifications.instance.showWaitingConnection(
      pendingCount: pending.length,
    );
    // ignore: avoid_print
    print('[UploadQueueWorker] Notification shown: waitingConnection');

    // Esperar conexión con timeout
    final hasConnection = await ConnectivityWaiter().waitForConnection();
    // ignore: avoid_print
    print('[UploadQueueWorker] ConnectivityWaiter result: $hasConnection');
    
    if (!_isRunning) return;
    
    // Si no hay conexión después del timeout, ir a sleep esperando conectividad
    if (!hasConnection) {
      // ignore: avoid_print
      print('[UploadQueueWorker] No connection after timeout, going to passive wait...');
      await _waitForConnectivityPassively(queueBox, pending.length);
      return; // Volver al loop, que verificará items de nuevo
    }

    // Procesar items
    _state = WorkerState.uploading;
    await WorkerNotifications.instance.showUploading(
      current: 0,
      total: pending.length,
    );
    // ignore: avoid_print
    print('[UploadQueueWorker] Notification shown: uploading');

    await _processPendingItems(pending, queueBox);
  }

  /// Espera pasivamente (sin polling) hasta que haya conectividad.
  /// Usa el listener de Connectivity para despertar cuando haya red.
  /// También se despierta si el usuario toca "Reintentar" en la notificación.
  /// NO tiene timeout - espera indefinidamente hasta tener conexión.
  Future<void> _waitForConnectivityPassively(
    Box<QueueItemModel> queueBox,
    int pendingCount,
  ) async {
    // ignore: avoid_print
    print('[UploadQueueWorker] Entering passive connectivity wait (indefinite)...');
    
    _state = WorkerState.waitingForConnection;
    await WorkerNotifications.instance.showWaitingConnection(
      pendingCount: pendingCount,
    );

    final completer = Completer<void>();
    StreamSubscription<List<ConnectivityResult>>? subscription;
    
    // Crear completer para retry manual desde notificación
    _retryCompleter = Completer<void>();

    // Listener de conectividad - se dispara cuando cambia el estado de red
    subscription = Connectivity().onConnectivityChanged.listen((results) {
      // ignore: avoid_print
      print('[UploadQueueWorker] Connectivity changed: $results');
      
      if (results.isNotEmpty && results.first != ConnectivityResult.none) {
        // ignore: avoid_print
        print('[UploadQueueWorker] Connection restored, waking up!');
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    });

    // También verificar inmediatamente por si ya hay conexión
    final currentResults = await Connectivity().checkConnectivity();
    if (currentResults.any((r) => r != ConnectivityResult.none)) {
      // ignore: avoid_print
      print('[UploadQueueWorker] Already have connection!');
      if (!completer.isCompleted) {
        completer.complete();
      }
    }

    // Esperar hasta que:
    // 1. Haya conexión (completer)
    // 2. El usuario toque "Reintentar" (_retryCompleter)
    // Lo que ocurra primero
    await Future.any([
      completer.future,
      _retryCompleter!.future,
    ]);

    // Cleanup
    await subscription.cancel();
    _retryCompleter = null;
    
    // ignore: avoid_print
    print('[UploadQueueWorker] Exiting passive connectivity wait');
  }

  // ══════════════════════════════════════════════════════════════════════════
  // SLEEP / WAKE
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _goToSleep(Box<QueueItemModel> queueBox) async {
    // ignore: avoid_print
    print('[UploadQueueWorker] No pending items, going to sleep...');

    _state = WorkerState.sleeping;
    await WorkerNotifications.instance.cancel();

    _wakeCompleter = Completer<void>();

    // Suscribirse a cambios en la box
    _boxSubscription?.cancel();
    _boxSubscription = queueBox.watch().listen((event) {
      if (event.value != null) {
        final item = event.value as QueueItemModel;
        if (item.status == QueueItemStatus.pending) {
          _wake();
        }
      }
    });

    // También despertar si cambia conectividad (por si había retrying items)
    _connectivitySubscription?.cancel();
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((results) {
      if (results.isNotEmpty && results.first != ConnectivityResult.none) {
        final hasRetrying = _hasRetryingItems(queueBox);
        if (hasRetrying) _wake();
      }
    });

    // Timeout de sleep para revisar periódicamente
    _sleepTimer?.cancel();
    _sleepTimer = Timer(const Duration(minutes: 15), _wake);

    // Esperar wake
    await _wakeCompleter?.future;

    // Cleanup
    _boxSubscription?.cancel();
    _boxSubscription = null;
    _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    _sleepTimer?.cancel();
    _sleepTimer = null;
  }

  void _wake() {
    if (_wakeCompleter?.isCompleted == false) {
      // ignore: avoid_print
      print('[UploadQueueWorker] Waking up...');
      _wakeCompleter?.complete();
    }
  }

  bool _hasRetryingItems(Box<QueueItemModel> queueBox) {
    for (final key in queueBox.keys) {
      final item = queueBox.get(key);
      if (item?.status == QueueItemStatus.retrying) {
        final nextRetry = item!.nextRetryAt;
        if (nextRetry == null || nextRetry.isBefore(DateTime.now())) {
          return true;
        }
      }
    }
    return false;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PROCESS ITEMS
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _processPendingItems(
    List<QueueItemModel> items,
    Box<QueueItemModel> queueBox,
  ) async {
    final mappingsBox = await Hive.openBox<dynamic>(HiveBoxes.mappings);
    final draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);

    final processor = ItemProcessor(
      supabase: await _getSupabaseClient(),
    );

    final completedLocalIds = <String>[];

    for (var i = 0; i < items.length && _isRunning; i++) {
      final item = items[i];

      await WorkerNotifications.instance.showUploading(
        current: i + 1,
        total: items.length,
      );

      final result = await processor.process(
        item: item,
        queueBox: queueBox,
        mappingsBox: mappingsBox,
      );

      switch (result) {
        case UploadSuccess(:final remoteId, :final alreadyExists):
          _successCount++;
          completedLocalIds.add(item.localId);
          // ignore: avoid_print
          print('[UploadQueueWorker] Success: ${item.localId} -> $remoteId (exists: $alreadyExists)');

        case UploadRetryLater(:final reason, :final delay):
          // Se reintentará después según el delay calculado
          // ignore: avoid_print
          print('[UploadQueueWorker] Retry later: ${item.localId} in ${delay.inSeconds}s - $reason');

        case UploadPermanentFailure(:final reason):
          _failedCount++;
          await WorkerNotifications.instance.showError(
            message: 'Error en reporte ${item.localId.substring(0, 8)}',
          );
          // ignore: avoid_print
          print('[UploadQueueWorker] Permanent failure: ${item.localId} - $reason');
      }
    }

    // Cleanup: eliminar items completados de la cola
    if (completedLocalIds.isNotEmpty) {
      await _deleteCompletedQueueItems(queueBox, completedLocalIds);
    }

    // Mostrar notificación final
    await _showFinalNotification();
  }

  Future<void> _showFinalNotification() async {
    if (_successCount > 0 && _failedCount == 0) {
      await WorkerNotifications.instance.showSuccess(count: _successCount);
      _resetStats();
    } else if (_failedCount > 0) {
      // La notificación de error ya se mostró por item
      _resetStats();
    } else {
      await WorkerNotifications.instance.cancel();
    }
  }

  void _resetStats() {
    _successCount = 0;
    _failedCount = 0;
  }

  /// Elimina items completados de la cola.
  Future<void> _deleteCompletedQueueItems(
    Box<QueueItemModel> queueBox,
    List<String> completedLocalIds,
  ) async {
    for (final localId in completedLocalIds) {
      // Buscar y eliminar el item por localId
      final keyToDelete = queueBox.keys.cast<String?>().firstWhere(
        (key) => queueBox.get(key)?.localId == localId,
        orElse: () => null,
      );
      if (keyToDelete != null) {
        await queueBox.delete(keyToDelete);
        // ignore: avoid_print
        print('[UploadQueueWorker] Queue item eliminado: $localId');
      }
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ══════════════════════════════════════════════════════════════════════════

  Future<Box<QueueItemModel>> _openQueueBox() async {
    if (!Hive.isBoxOpen(HiveBoxes.queue)) {
      return Hive.openBox<QueueItemModel>(HiveBoxes.queue);
    }
    return Hive.box<QueueItemModel>(HiveBoxes.queue);
  }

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

    // Ordenar por createdAt
    items.sort((a, b) => a.createdAt.compareTo(b.createdAt));

    return items;
  }

  Future<SupabaseClient> _getSupabaseClient() async {
    // El cliente se obtiene del WorkerSupabaseClient que maneja auth en isolates
    final client = await WorkerSupabaseClient.initialize();
    if (client == null) {
      throw StateError('No se pudo inicializar WorkerSupabaseClient');
    }
    return client;
  }
}

// ════════════════════════════════════════════════════════════════════════════
// STATIC ENTRY POINT FOR WORKMANAGER
// ════════════════════════════════════════════════════════════════════════════

/// Punto de entrada para WorkManager.
///
/// Esta función se ejecuta en el isolate de WorkManager.
Future<bool> uploadQueueWorkerTask() async {
  try {
    // Inicializar Hive si no está inicializado
    // (WorkManager corre en un isolate separado)
    if (!Hive.isBoxOpen(HiveBoxes.queue)) {
      // El path se obtiene del path_provider en el main isolate
      // y se pasa a través de shared_preferences o similar
      // Por ahora asumimos que ya está inicializado
    }

    // Registrar adapters si no están registrados
    _registerAdaptersIfNeeded();

    // Abrir boxes necesarios
    final queueBox = await Hive.openBox<QueueItemModel>(HiveBoxes.queue);
    final mappingsBox = await Hive.openBox<dynamic>(HiveBoxes.mappings);
    final draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);

    // Obtener items pendientes
    final pending = <QueueItemModel>[];
    final now = DateTime.now();

    for (final key in queueBox.keys) {
      final item = queueBox.get(key);
      if (item == null) continue;

      if (item.status == QueueItemStatus.pending) {
        pending.add(item);
      } else if (item.status == QueueItemStatus.retrying) {
        final nextRetry = item.nextRetryAt;
        if (nextRetry == null || nextRetry.isBefore(now)) {
          pending.add(item);
        }
      }
    }

    if (pending.isEmpty) {
      // ignore: avoid_print
      print('[WorkerTask] No pending items');
      return true;
    }

    // Verificar conexión
    final connectivity = await Connectivity().checkConnectivity();
    if (connectivity.isEmpty || connectivity.first == ConnectivityResult.none) {
      await WorkerNotifications.instance.showWaitingConnection(
        pendingCount: pending.length,
      );
      // ignore: avoid_print
      print('[WorkerTask] No connection, waiting...');

      // Esperar conexión con timeout
      final hasConnection = await ConnectivityWaiter().waitForConnection(
        timeout: const Duration(minutes: 5),
      );

      if (!hasConnection) {
        // ignore: avoid_print
        print('[WorkerTask] Still no connection after 5min');
        return false; // WorkManager reintentará
      }
    }

    // Procesar
    await WorkerNotifications.instance.showUploading(
      current: 0,
      total: pending.length,
    );

    final processor = ItemProcessor(
      supabase: await _getWorkerSupabaseClient(),
    );

    var successCount = 0;
    var failedCount = 0;
    final completedLocalIds = <String>[];

    for (var i = 0; i < pending.length; i++) {
      final item = pending[i];

      await WorkerNotifications.instance.showUploading(
        current: i + 1,
        total: pending.length,
      );

      final result = await processor.process(
        item: item,
        queueBox: queueBox,
        mappingsBox: mappingsBox,
      );

      switch (result) {
        case UploadSuccess():
          successCount++;
          completedLocalIds.add(item.localId);
        case UploadRetryLater():
          // Se reintentará después
          break;
        case UploadPermanentFailure():
          failedCount++;
          await WorkerNotifications.instance.showError(
            message: 'Error en reporte ${item.localId.substring(0, 8)}',
          );
      }
    }

    // Cleanup: eliminar items completados de la cola
    if (completedLocalIds.isNotEmpty) {
      for (final localId in completedLocalIds) {
        // Buscar y eliminar el item por localId
        final keyToDelete = queueBox.keys.cast<String?>().firstWhere(
          (key) => queueBox.get(key)?.localId == localId,
          orElse: () => null,
        );
        if (keyToDelete != null) {
          await queueBox.delete(keyToDelete);
        }
      }
    }

    // Notificación final
    if (successCount > 0 && failedCount == 0) {
      await WorkerNotifications.instance.showSuccess(count: successCount);
    }

    return true;
  } catch (e, stack) {
    // ignore: avoid_print
    print('[WorkerTask] Error: $e\n$stack');
    return false;
  }
}

void _registerAdaptersIfNeeded() {
  if (!Hive.isAdapterRegistered(0)) {
    Hive.registerAdapter(QueueItemModelAdapter());
  }
  if (!Hive.isAdapterRegistered(1)) {
    Hive.registerAdapter(QueueItemStatusAdapter());
  }
  if (!Hive.isAdapterRegistered(2)) {
    Hive.registerAdapter(ReportDraftModelAdapter());
  }
  if (!Hive.isAdapterRegistered(3)) {
    Hive.registerAdapter(DraftStatusAdapter());
  }
}

Future<SupabaseClient> _getWorkerSupabaseClient() async {
  final client = await WorkerSupabaseClient.initialize();
  if (client == null) {
    throw StateError('No se pudo inicializar WorkerSupabaseClient');
  }
  return client;
}
