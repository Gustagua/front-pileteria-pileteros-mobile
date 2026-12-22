# Arquitectura de Colas Modular

> **Obsoleto (SYNC-40, mobile#44).** Este documento describe la cola vieja y el worker de Workmanager, que ya se retiraron: hoy la cola es una sola, la del motor de sincronización ([`cableado-del-motor.md`](./cableado-del-motor.md), [`almacen-hive.md`](./almacen-hive.md), [`subidor-de-fotos.md`](./subidor-de-fotos.md)). Se conserva por su historia; su reescritura es SYNC-45.

> **Estado**: RFC (Request for Comments)  
> **Fecha**: 2 de febrero de 2026  
> **Aplica a**: GPG Mobile

## Resumen

Sistema de colas extensible para sincronización offline-first, diseñado para soportar múltiples tipos de datos (reportes, visitas, notificaciones, stock) con una arquitectura plug-and-play.

## Problema

El sistema actual tiene la cola de reportes acoplada directamente al `BackgroundSyncService`. Para agregar nuevas colas (visitas, notificaciones, stock) tendríamos que:

1. Modificar código existente (violación Open-Closed)
2. Mezclar lógica de diferentes dominios
3. Dificultar testing y mantenimiento

## Solución: Queue Orchestrator + Processors

```
┌─────────────────────────────────────────────────────────────────────────┐
│                           ARQUITECTURA                                   │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│                        ┌─────────────────────┐                          │
│                        │    WORKMANAGER      │                          │
│                        │    (Android/iOS)    │                          │
│                        └──────────┬──────────┘                          │
│                                   │                                      │
│                                   ▼                                      │
│                        ┌─────────────────────┐                          │
│                        │  QUEUE ORCHESTRATOR │                          │
│                        │                     │                          │
│                        │  - scheduleSync()   │                          │
│                        │  - processAll()     │                          │
│                        │  - register(proc)   │                          │
│                        └──────────┬──────────┘                          │
│                                   │                                      │
│            ┌──────────────────────┼──────────────────────┐              │
│            │                      │                      │              │
│            ▼                      ▼                      ▼              │
│   ┌────────────────┐    ┌────────────────┐    ┌────────────────┐       │
│   │ ReportProcessor│    │ VisitaProcessor│    │ NotifProcessor │       │
│   │                │    │                │    │                │       │
│   │ Priority: 1    │    │ Priority: 2    │    │ Priority: 3    │       │
│   │ Box: queue     │    │ Box: visita_q  │    │ Box: notif_q   │       │
│   └───────┬────────┘    └───────┬────────┘    └───────┬────────┘       │
│           │                     │                     │                 │
│           ▼                     ▼                     ▼                 │
│   ┌────────────────┐    ┌────────────────┐    ┌────────────────┐       │
│   │   Hive Box     │    │   Hive Box     │    │   Hive Box     │       │
│   │ReportQueueItem │    │VisitaQueueItem │    │ NotifRetryItem │       │
│   └────────────────┘    └────────────────┘    └────────────────┘       │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

## Interfaces

### QueueProcessor

```dart
/// Procesador de una cola específica.
/// 
/// Cada tipo de dato (reportes, visitas, etc.) implementa su propio processor.
/// El orchestrator los coordina.
abstract interface class QueueProcessor {
  /// Identificador único del processor.
  /// Ejemplo: 'report', 'visita', 'notification'
  String get id;
  
  /// Prioridad de procesamiento (menor = más prioritario).
  /// Ejemplo: reportes=1, visitas=2, notificaciones=3
  int get priority;
  
  /// Nombre del Hive box donde se almacenan los items.
  String get boxName;
  
  /// TypeId del adapter Hive para los items.
  int get hiveTypeId;
  
  /// Inicializa el processor (abre box, registra adapters).
  Future<void> initialize();
  
  /// Retorna true si hay items pendientes.
  Future<bool> hasPending();
  
  /// Cuenta items por estado.
  Future<Map<QueueStatus, int>> countByStatus();
  
  /// Procesa el siguiente item pendiente.
  /// Retorna el resultado del procesamiento.
  Future<ProcessResult> processNext();
  
  /// Procesa todos los items pendientes.
  /// Retorna resumen de resultados.
  Future<ProcessSummary> processAll();
  
  /// Limpia items completados.
  Future<int> cleanupCompleted();
  
  /// Cierra recursos (box, etc).
  Future<void> dispose();
}
```

### QueueStatus (Compartido)

```dart
/// Estado de un item en cualquier cola.
enum QueueStatus {
  /// Pendiente de procesar
  pending,
  
  /// Procesándose actualmente
  processing,
  
  /// Esperando retry (con backoff)
  retrying,
  
  /// Procesado exitosamente
  completed,
  
  /// Fallo permanente (no reintentar)
  failed,
}
```

### ProcessResult

```dart
/// Resultado de procesar un item.
sealed class ProcessResult {
  const ProcessResult();
}

/// Procesado exitosamente.
class ProcessSuccess extends ProcessResult {
  const ProcessSuccess({
    this.remoteId,
    this.alreadyExisted = false,
  });
  
  final String? remoteId;
  final bool alreadyExisted;
}

/// Retry programado.
class ProcessRetry extends ProcessResult {
  const ProcessRetry({
    required this.reason,
    required this.nextRetryAt,
    required this.attemptCount,
  });
  
  final String reason;
  final DateTime nextRetryAt;
  final int attemptCount;
}

/// Fallo permanente.
class ProcessFailure extends ProcessResult {
  const ProcessFailure({
    required this.reason,
    this.shouldNotify = false,
  });
  
  final String reason;
  final bool shouldNotify;
}

/// No había items pendientes.
class ProcessEmpty extends ProcessResult {
  const ProcessEmpty();
}
```

### ProcessSummary

```dart
/// Resumen de procesamiento de una cola.
class ProcessSummary {
  const ProcessSummary({
    required this.processorId,
    required this.totalProcessed,
    required this.successCount,
    required this.retryCount,
    required this.failureCount,
    required this.duration,
    this.errors = const [],
  });
  
  final String processorId;
  final int totalProcessed;
  final int successCount;
  final int retryCount;
  final int failureCount;
  final Duration duration;
  final List<String> errors;
  
  bool get hasFailures => failureCount > 0;
  bool get allSuccessful => failureCount == 0 && retryCount == 0;
}
```

## QueueOrchestrator

```dart
/// Orquestador de colas.
/// 
/// Coordina múltiples processors y gestiona el scheduling con WorkManager.
class QueueOrchestrator {
  QueueOrchestrator({
    required LoggerPort logger,
  }) : _logger = logger;
  
  final LoggerPort _logger;
  final List<QueueProcessor> _processors = [];
  bool _initialized = false;
  
  /// Registra un processor.
  /// Los processors se ordenan por prioridad automáticamente.
  void register(QueueProcessor processor) {
    _processors.add(processor);
    _processors.sort((a, b) => a.priority.compareTo(b.priority));
    _logger.info('Registered processor', ctx: {
      'id': processor.id,
      'priority': processor.priority,
    });
  }
  
  /// Inicializa todos los processors.
  Future<void> initialize() async {
    if (_initialized) return;
    
    for (final processor in _processors) {
      await processor.initialize();
    }
    _initialized = true;
  }
  
  /// Verifica si alguna cola tiene pendientes.
  Future<bool> hasAnyPending() async {
    for (final processor in _processors) {
      if (await processor.hasPending()) return true;
    }
    return false;
  }
  
  /// Procesa todas las colas en orden de prioridad.
  Future<List<ProcessSummary>> processAll() async {
    final summaries = <ProcessSummary>[];
    
    for (final processor in _processors) {
      final summary = await processor.processAll();
      summaries.add(summary);
      
      _logger.info('Processed queue', ctx: {
        'processor': processor.id,
        'success': summary.successCount,
        'retry': summary.retryCount,
        'failed': summary.failureCount,
      });
    }
    
    return summaries;
  }
  
  /// Obtiene estadísticas de todas las colas.
  Future<Map<String, Map<QueueStatus, int>>> getAllStats() async {
    final stats = <String, Map<QueueStatus, int>>{};
    
    for (final processor in _processors) {
      stats[processor.id] = await processor.countByStatus();
    }
    
    return stats;
  }
  
  /// Cierra todos los processors.
  Future<void> dispose() async {
    for (final processor in _processors) {
      await processor.dispose();
    }
    _processors.clear();
    _initialized = false;
  }
}
```

## Implementación Base

Para reducir boilerplate, proporcionamos una clase base:

```dart
/// Implementación base de QueueProcessor.
/// 
/// Maneja la lógica común de Hive, retry, backoff, etc.
/// Subclases solo implementan la lógica específica de su dominio.
abstract class BaseQueueProcessor<T extends HiveObject> implements QueueProcessor {
  BaseQueueProcessor({
    required this.id,
    required this.priority,
    required this.boxName,
    required this.hiveTypeId,
    this.maxRetries = 5,
    this.baseBackoffSeconds = 30,
  });
  
  @override
  final String id;
  
  @override
  final int priority;
  
  @override
  final String boxName;
  
  @override
  final int hiveTypeId;
  
  final int maxRetries;
  final int baseBackoffSeconds;
  
  Box<T>? _box;
  
  /// Adapter Hive para el tipo T.
  /// Subclases deben proporcionar esto.
  TypeAdapter<T> get adapter;
  
  /// Obtiene items pendientes del box.
  List<T> getPendingItems(Box<T> box);
  
  /// Procesa un item específico.
  /// Retorna el resultado del procesamiento.
  Future<ProcessResult> processItem(T item);
  
  /// Actualiza el estado de un item.
  Future<void> updateItemStatus(T item, QueueStatus status, {String? error});
  
  /// Marca un item como completado y lo elimina.
  Future<void> markCompleted(T item);
  
  @override
  Future<void> initialize() async {
    if (!Hive.isAdapterRegistered(hiveTypeId)) {
      Hive.registerAdapter(adapter);
    }
    _box = await Hive.openBox<T>(boxName);
  }
  
  @override
  Future<bool> hasPending() async {
    if (_box == null) return false;
    return getPendingItems(_box!).isNotEmpty;
  }
  
  @override
  Future<ProcessResult> processNext() async {
    if (_box == null) return const ProcessEmpty();
    
    final pending = getPendingItems(_box!);
    if (pending.isEmpty) return const ProcessEmpty();
    
    final item = pending.first;
    return await processItem(item);
  }
  
  @override
  Future<ProcessSummary> processAll() async {
    final stopwatch = Stopwatch()..start();
    var successCount = 0;
    var retryCount = 0;
    var failureCount = 0;
    final errors = <String>[];
    
    while (true) {
      final result = await processNext();
      
      switch (result) {
        case ProcessSuccess():
          successCount++;
        case ProcessRetry():
          retryCount++;
        case ProcessFailure(:final reason):
          failureCount++;
          errors.add(reason);
        case ProcessEmpty():
          // No más pendientes
          break;
      }
      
      if (result is ProcessEmpty) break;
    }
    
    stopwatch.stop();
    
    return ProcessSummary(
      processorId: id,
      totalProcessed: successCount + retryCount + failureCount,
      successCount: successCount,
      retryCount: retryCount,
      failureCount: failureCount,
      duration: stopwatch.elapsed,
      errors: errors,
    );
  }
  
  /// Calcula backoff exponencial.
  Duration calculateBackoff(int attemptCount) {
    final multiplier = 1 << attemptCount; // 2^attemptCount
    final seconds = (baseBackoffSeconds * multiplier).clamp(30, 300);
    return Duration(seconds: seconds);
  }
  
  @override
  Future<void> dispose() async {
    await _box?.close();
    _box = null;
  }
}
```

## Ejemplo: VisitaProcessor

```dart
class VisitaProcessor extends BaseQueueProcessor<VisitaQueueItem> {
  VisitaProcessor({
    required SupabaseClient supabase,
  })  : _supabase = supabase,
        super(
          id: 'visita',
          priority: 2,
          boxName: HiveBoxes.visitaQueue,
          hiveTypeId: 20,
        );
  
  final SupabaseClient _supabase;
  
  @override
  TypeAdapter<VisitaQueueItem> get adapter => VisitaQueueItemAdapter();
  
  @override
  List<VisitaQueueItem> getPendingItems(Box<VisitaQueueItem> box) {
    final now = DateTime.now();
    return box.values.where((item) {
      if (item.status == QueueStatus.pending) return true;
      if (item.status == QueueStatus.retrying) {
        return item.nextRetryAt?.isBefore(now) ?? true;
      }
      return false;
    }).toList();
  }
  
  @override
  Future<ProcessResult> processItem(VisitaQueueItem item) async {
    try {
      await _supabase.from('pileteria.visitas').insert({
        'visita_id': item.visitaId,
        'piletero_id': item.pileteroId,
        'cuenta_id': item.cuentaId,
        'tipo': item.tipo,
        'timestamp': item.timestamp.toIso8601String(),
        'latitud': item.latitud,
        'longitud': item.longitud,
        'precision_metros': item.precisionMetros,
        'observacion': item.observacion,
        'client_local_id': item.clientLocalId,
      });
      
      await markCompleted(item);
      return const ProcessSuccess();
      
    } on PostgrestException catch (e) {
      // 409 = ya existe (idempotencia)
      if (e.code == '409' || e.code == '23505') {
        await markCompleted(item);
        return const ProcessSuccess(alreadyExisted: true);
      }
      
      // Errores permanentes
      if (['400', '404', '422'].contains(e.code)) {
        await updateItemStatus(item, QueueStatus.failed, error: e.toString());
        return ProcessFailure(reason: e.toString());
      }
      
      // Otros = transitorio
      return await _handleRetry(item, e.toString());
      
    } on SocketException catch (e) {
      return await _handleRetry(item, 'No connection: $e');
      
    } catch (e) {
      return await _handleRetry(item, e.toString());
    }
  }
  
  Future<ProcessResult> _handleRetry(VisitaQueueItem item, String reason) async {
    if (item.attemptCount >= maxRetries) {
      await updateItemStatus(item, QueueStatus.failed, error: reason);
      return ProcessFailure(reason: 'Max retries exceeded: $reason');
    }
    
    final nextRetry = DateTime.now().add(calculateBackoff(item.attemptCount));
    await updateItemStatus(item, QueueStatus.retrying, error: reason);
    
    return ProcessRetry(
      reason: reason,
      nextRetryAt: nextRetry,
      attemptCount: item.attemptCount + 1,
    );
  }
  
  @override
  Future<void> updateItemStatus(
    VisitaQueueItem item,
    QueueStatus status, {
    String? error,
  }) async {
    final updated = item.copyWith(
      status: status,
      lastError: error,
      attemptCount: status == QueueStatus.retrying 
          ? item.attemptCount + 1 
          : item.attemptCount,
      nextRetryAt: status == QueueStatus.retrying
          ? DateTime.now().add(calculateBackoff(item.attemptCount))
          : null,
    );
    await _box?.put(item.key, updated);
  }
  
  @override
  Future<void> markCompleted(VisitaQueueItem item) async {
    await _box?.delete(item.key);
  }
}
```

## Integración con WorkManager

El `_callbackDispatcher` se simplifica:

```dart
@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      await Hive.initFlutter();
      
      // Crear orchestrator
      final orchestrator = QueueOrchestrator(logger: WorkerLogger());
      
      // Registrar processors según la tarea
      switch (taskName) {
        case WorkmanagerIds.queueProcessorTask:
          // Procesar todas las colas
          orchestrator.register(ReportProcessor(supabase: await _getSupabase()));
          orchestrator.register(VisitaProcessor(supabase: await _getSupabase()));
          orchestrator.register(NotificationProcessor());
          break;
          
        case WorkmanagerIds.reportUploadTask:
          // Solo reportes
          orchestrator.register(ReportProcessor(supabase: await _getSupabase()));
          break;
          
        case WorkmanagerIds.visitaUploadTask:
          // Solo visitas
          orchestrator.register(VisitaProcessor(supabase: await _getSupabase()));
          break;
      }
      
      // Inicializar y procesar
      await orchestrator.initialize();
      final summaries = await orchestrator.processAll();
      
      // Notificaciones según resultados
      await _showResultNotifications(summaries);
      
      // Limpiar
      await orchestrator.dispose();
      
      return true;
    } catch (e) {
      return false;
    }
  });
}
```

## Hive Models

### VisitaQueueItem

```dart
@HiveType(typeId: 20)
class VisitaQueueItem extends HiveObject {
  @HiveField(0)
  final String clientLocalId;
  
  @HiveField(1)
  final String visitaId;
  
  @HiveField(2)
  final String pileteroId;
  
  @HiveField(3)
  final String cuentaId;
  
  @HiveField(4)
  final String tipo; // 'entrada' | 'salida'
  
  @HiveField(5)
  final DateTime timestamp;
  
  @HiveField(6)
  final double? latitud;
  
  @HiveField(7)
  final double? longitud;
  
  @HiveField(8)
  final int? precisionMetros;
  
  @HiveField(9)
  final String? observacion;
  
  @HiveField(10)
  final QueueStatus status;
  
  @HiveField(11)
  final int attemptCount;
  
  @HiveField(12)
  final DateTime? nextRetryAt;
  
  @HiveField(13)
  final String? lastError;
  
  @HiveField(14)
  final DateTime createdAt;
}
```

## Testing

```dart
// test/infra/sync/queue_orchestrator_test.dart

void main() {
  group('[QUEUE] QueueOrchestrator', () {
    late QueueOrchestrator orchestrator;
    late MockQueueProcessor mockProcessor1;
    late MockQueueProcessor mockProcessor2;
    
    setUp(() {
      orchestrator = QueueOrchestrator(logger: MockLogger());
      mockProcessor1 = MockQueueProcessor(id: 'proc1', priority: 1);
      mockProcessor2 = MockQueueProcessor(id: 'proc2', priority: 2);
    });
    
    test('procesa en orden de prioridad', () async {
      orchestrator.register(mockProcessor2); // Prioridad 2
      orchestrator.register(mockProcessor1); // Prioridad 1
      
      await orchestrator.processAll();
      
      // proc1 debe procesarse primero aunque se registró después
      verify(() => mockProcessor1.processAll()).called(1);
      verify(() => mockProcessor2.processAll()).called(1);
      
      // Verificar orden
      verifyInOrder([
        () => mockProcessor1.processAll(),
        () => mockProcessor2.processAll(),
      ]);
    });
    
    test('continúa si un processor falla', () async {
      when(() => mockProcessor1.processAll())
          .thenThrow(Exception('Simulated failure'));
      
      orchestrator.register(mockProcessor1);
      orchestrator.register(mockProcessor2);
      
      await orchestrator.processAll();
      
      // proc2 aún debe ejecutarse
      verify(() => mockProcessor2.processAll()).called(1);
    });
  });
}
```

## Ventajas de esta Arquitectura

| Aspecto | Beneficio |
|---------|-----------|
| **Open-Closed** | Agregar cola = crear nuevo Processor, no modificar existentes |
| **Single Responsibility** | Cada Processor maneja solo su dominio |
| **Testeable** | Processors se testean aislados con mocks |
| **Mantenible** | Código localizado por feature |
| **Extensible** | Plug-and-play de nuevas colas |
| **Debugging** | Estado visible por cola |
| **Prioridades** | Control fino sobre qué procesar primero |

## Desventajas y Trade-offs

| Aspecto | Costo |
|---------|-------|
| **Boilerplate** | Más código inicial para crear Processor |
| **Hive Boxes** | Múltiples boxes (pero bien organizadas) |
| **Complejidad** | Orchestrator añade una capa de abstracción |
| **Memory** | Cada box usa algo de memoria |

**Mitigación**: La clase `BaseQueueProcessor` reduce significativamente el boilerplate.

---

## Sistema de Notificaciones Unificado

### Problema Original

El sistema anterior tenía **dos servicios de notificaciones compitiendo**:

1. `_WorkerNotifications` - usaba desde el isolate del worker (ID 100)
2. `NotificationService` - usaba desde la app principal (ID 1)

**Resultado**: Notificaciones duplicadas o colgadas cuando:
- El worker mostraba "Esperando conexión" 
- Luego se cerraba por timeout
- La app mostraba OTRA notificación con ID diferente
- Al volver conexión, el worker actualizaba SU notificación pero la otra quedaba

### Solución: WorkerNotificationService

Un servicio unificado que usan TODOS los componentes:

```
┌─────────────────────────────────────────────────────────────────────────┐
│                     NOTIFICACIONES UNIFICADAS                            │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│   ┌──────────────┐  ┌──────────────┐  ┌──────────────┐                  │
│   │  WorkManager │  │   main.dart  │  │    Banner    │                  │
│   │   (isolate)  │  │  (lifecycle) │  │    (UI)      │                  │
│   └──────┬───────┘  └──────┬───────┘  └──────┬───────┘                  │
│          │                 │                 │                           │
│          └─────────────────┼─────────────────┘                           │
│                            │                                             │
│                            ▼                                             │
│              ┌─────────────────────────────┐                            │
│              │  WorkerNotificationService  │                            │
│              │                             │                            │
│              │  IDs fijos:                 │                            │
│              │  - Progress: 100            │                            │
│              │  - Result: 101              │                            │
│              │                             │                            │
│              │  Estados:                   │                            │
│              │  - waitingConnection        │                            │
│              │  - uploading                │                            │
│              │  - noConnection             │                            │
│              │  - success                  │                            │
│              │  - partialError             │                            │
│              └─────────────────────────────┘                            │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

### Flujo de Notificaciones

```
Usuario encola reporte
        │
        ▼
┌───────────────────────┐
│ WorkManager arranca   │
│ showProgress(waiting) │  ← ID 100: "Reportes pendientes"
└───────────┬───────────┘
            │
    ┌───────┴───────┐
    │ ¿Hay conexión?│
    └───────┬───────┘
            │
    ┌───────┴───────┐         ┌─────────────────────────┐
    │     NO        │────────►│ showProgress(noConn)    │
    └───────────────┘         │ ID 100: "Sin conexión"  │
            │                 └─────────────────────────┘
            │ SÍ
            ▼
┌───────────────────────┐
│ showProgress(upload)  │  ← ID 100: "Subiendo 1/3"
│ (actualiza mismo ID)  │
└───────────┬───────────┘
            │
    ┌───────┴───────┐
    │  ¿Terminó?    │
    └───────┬───────┘
            │
    ┌───────┴───────┐
    │     SÍ        │
    └───────┬───────┘
            │
            ▼
┌───────────────────────┐
│ cancelProgress()      │  ← Cancela ID 100
│ showResult(success)   │  ← ID 101: "¡Reportes enviados!"
└───────────────────────┘
```

### Responsabilidades

| Componente | Cuándo notifica | Método |
|------------|-----------------|--------|
| **Worker** | Durante procesamiento | `showProgress(uploading, n/m)` |
| **Worker** | Al terminar | `showResult(success/failed)` |
| **Worker** | Sin conexión después de timeout | `showProgress(noConnection)` |
| **main.dart** | Al pausar app con pendientes | `showProgress(waitingConnection)` |
| **Banner** | Cuando hay pendientes (no procesando) | `showProgress(waitingConnection)` |
| **Banner** | Cuando cola vacía | `cancelProgress()` |

### Regla de Oro

> **El Worker tiene prioridad**: Cuando el worker está activo (uploading > 0), 
> la app NO debe actualizar notificaciones porque el worker las gestiona.

```dart
void _updateSystemNotification(UploadStatus status) {
  // Solo actualizar cuando hay items y NO está procesando
  if (status.hasItems && !status.isProcessing) {
    WorkerNotificationService.showProgress(...);
  } else if (!status.hasItems) {
    WorkerNotificationService.cancelProgress();
  }
  // Cuando procesa, el worker maneja las notificaciones
}
```

### Ubicación del Código

```
lib/infra/notifications/
├── notification_service.dart          # Notificaciones in-app (push locales)
├── push_notification_service.dart     # FCM push remoto
└── worker_notification_service.dart   # ← NUEVO: Cola de sync (unificado)
```

---

## Próximos Pasos

1. Implementar `QueueOrchestrator` y `BaseQueueProcessor`
2. Refactorizar código actual de reportes a `ReportProcessor`
3. Implementar `VisitaProcessor`
4. (Futuro) `NotificationRetryProcessor`
5. (Futuro) `StockUsageProcessor`
