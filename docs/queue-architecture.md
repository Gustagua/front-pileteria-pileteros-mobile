# Arquitectura de Colas - GPG Mobile

> **Obsoleto (SYNC-40, mobile#44).** Este documento describe la cola vieja y el worker de Workmanager, que ya se retiraron: hoy la cola es una sola, la del motor de sincronización ([`cableado-del-motor.md`](./cableado-del-motor.md), [`almacen-hive.md`](./almacen-hive.md), [`subidor-de-fotos.md`](./subidor-de-fotos.md)). Se conserva por su historia; su reescritura es SYNC-45.

Sistema de colas modulares para sincronización offline-first.

## Visión General

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                          QUEUE SYSTEM                                        │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│   ┌──────────────────┐    ┌──────────────────┐    ┌──────────────────┐      │
│   │ QueueOrchestrator│────│ BaseQueueProcessor│────│ QueueRetryPolicy │      │
│   │ (coordina todos) │    │ (lógica común)   │    │ (retry unificado)│      │
│   └──────────────────┘    └──────────────────┘    └──────────────────┘      │
│            │                       │                                         │
│            │              ┌────────┴────────┐                               │
│            │              ▼                 ▼                               │
│            │    ┌────────────────┐ ┌────────────────┐                       │
│            │    │VisitaProcessor │ │NotificationProc│ ... más processors    │
│            │    │  (prioridad 2) │ │  (prioridad 10)│                       │
│            │    └────────────────┘ └────────────────┘                       │
│            │              │                 │                               │
│            │              ▼                 ▼                               │
│            │    ┌────────────────┐ ┌────────────────┐                       │
│            │    │  Hive Box      │ │   Hive Box     │  Persistencia local   │
│            │    │ (visitaQueue)  │ │ (notifRetry)   │                       │
│            └────┴────────────────┴─┴────────────────┘                       │
│                                                                              │
└─────────────────────────────────────────────────────────────────────────────┘
```

## Componentes Principales

### 1. QueueOrchestrator

Coordina todos los processors registrados.

```dart
final orchestrator = QueueOrchestrator(logger: logger);

// Registrar processors
orchestrator.register(VisitaProcessor(supabase: client, logger: logger));
orchestrator.register(NotificationProcessor(supabase: client, logger: logger));
orchestrator.register(StockUsageProcessor(supabase: client, logger: logger));

// Ejecutar procesamiento ordenado por prioridad
await orchestrator.processAll();
```

**Características:**
- Procesa colas por prioridad (menor número = mayor prioridad)
- Mantiene estadísticas de procesamiento
- Maneja errores por processor sin afectar otros

### 2. BaseQueueProcessor<T>

Clase base abstracta que implementa lógica común:

```dart
class MiProcessor extends BaseQueueProcessor<MiQueueItem> {
  MiProcessor({required super.logger})
      : super(
          id: 'mi_processor',
          priority: 5,
          boxName: 'mi_queue_box',
          hiveTypeId: 63,
          retryPolicy: QueueRetryPolicy.standard, // opcional
        );

  @override
  List<MiQueueItem> getPendingItems(Box<MiQueueItem> box) {
    // Implementar filtrado de items pendientes
  }

  @override
  Future<ProcessResult> processItem(MiQueueItem item) async {
    try {
      // Lógica de procesamiento
      await markCompleted(item);
      return const ProcessSuccess();
    } catch (e) {
      return handleException(item, e); // Usa política centralizada
    }
  }

  @override
  Future<void> updateItemStatus(MiQueueItem item, QueueStatus status, {...}) {
    // Actualizar estado del item
  }
}
```

**Responsabilidades:**
- Abrir/cerrar Hive boxes
- Calcular backoff con jitter
- Manejar excepciones con política centralizada
- Marcar items como completados/fallidos

### 3. QueueRetryPolicy

Política de reintentos unificada para todas las colas.

```dart
// Presets disponibles
QueueRetryPolicy.standard      // 5 reintentos, 30s base, 5min max
QueueRetryPolicy.lowPriority   // 3 reintentos, 60s base (notificaciones)
QueueRetryPolicy.critical      // 10 reintentos, 15s base (reportes)

// Custom
QueueRetryPolicy(
  maxRetries: 7,
  baseBackoffSeconds: 20,
  maxBackoffSeconds: 600,
  jitterFactor: 0.2,
);
```

**Decisiones posibles:**

| Decisión | Cuándo | Acción |
|----------|--------|--------|
| `QueueRetryAfter` | Error transitorio (red, 5xx) | Programar retry con backoff |
| `QueueAbort` | Error permanente (400, 422, FK) | Marcar como failed, no reintentar |
| `QueueTreatAsSuccess` | Duplicado (23505, 409) | Eliminar de cola, considerar éxito |
| `QueueRefreshSession` | Token expirado (401) | Refrescar sesión y reintentar |

**Clasificación de errores:**

```
PostgrestException:
  - 23505, 409     → TreatAsSuccess (duplicado)
  - 23503          → Abort (FK violation)
  - 400, 404, 422  → Abort (datos inválidos)
  - 401, PGRST301  → RefreshSession
  - 5xx            → Retry

SocketException    → Retry (sin conexión)
TimeoutException   → Retry
StorageException   → Clasificación por statusCode
AuthException      → RefreshSession o Abort
```

## Processors Implementados

| Processor | Prioridad | Hive TypeId | Propósito |
|-----------|-----------|-------------|-----------|
| ReportProcessor | 1 | 70 | Upload de reportes |
| VisitaProcessor | 2 | 60 | Entradas/salidas de trabajo |
| StockUsageProcessor | 3 | 61 | Uso de productos |
| NotificationProcessor | 10 | 62 | Acciones de notificación (mark read, delete) |

## Modelo de Datos

### QueueItemMixin

Todos los items de cola deben implementar este mixin:

```dart
mixin QueueItemMixin {
  int get attemptCount;
  DateTime? get nextRetryAt;
  QueueStatus get status;
  String? get lastError;
}
```

### QueueStatus

```dart
enum QueueStatus {
  pending,     // Esperando procesamiento
  processing,  // En proceso
  retrying,    // Esperando retry
  completed,   // Éxito
  failed,      // Error permanente
}
```

### ProcessResult

```dart
sealed class ProcessResult {}

class ProcessSuccess extends ProcessResult {
  final bool alreadyExisted;  // true si era duplicado
  final String? remoteId;
}

class ProcessRetry extends ProcessResult {
  final String reason;
  final DateTime nextRetryAt;
  final int attemptCount;
}

class ProcessFailure extends ProcessResult {
  final String reason;
  final bool shouldNotify;  // Mostrar error al usuario
}
```

## Hive TypeIds

Rango reservado para colas: **60-69**

| TypeId | Clase |
|--------|-------|
| 60 | VisitaQueueItem |
| 61 | StockUsageQueueItem |
| 62 | NotificationRetryItem |
| 63-69 | Reservado para futuras colas |

## Flujo de Procesamiento

```
1. Item creado → status: pending
                    ↓
2. processItem()   → status: processing
                    ↓
              ┌─────┴─────┐
              │ ¿Éxito?   │
              └─────┬─────┘
           Sí       │       No
           ↓        │        ↓
3a. markCompleted() │   3b. handleException()
    status: completed    ↓
                    ┌────────────────────────────────┐
                    │ QueueRetryDecision             │
                    ├────────────────────────────────┤
                    │ retryAfter → status: retrying  │
                    │ abort → status: failed         │
                    │ treatAsSuccess → delete item   │
                    │ refreshSession → retry after 5s│
                    └────────────────────────────────┘
```

## Backoff Exponencial

Fórmula con jitter:

```
baseDelay = baseBackoffSeconds × 2^attemptCount
jitteredDelay = baseDelay × (1 - jitterFactor × random)
finalDelay = clamp(jitteredDelay, 30, maxBackoffSeconds)
```

**Ejemplo con policy.standard:**

| Intento | Delay Base | Con Jitter (~10%) | Real |
|---------|------------|-------------------|------|
| 1 | 60s | 54-60s | ~57s |
| 2 | 120s | 108-120s | ~114s |
| 3 | 240s | 216-240s | ~228s |
| 4 | 300s (max) | 270-300s | ~285s |
| 5 | 300s (max) | 270-300s | ~285s |

## Ejemplo: Agregar Nueva Cola

1. **Crear modelo de queue item:**

```dart
// lib/infra/sync/queue/models/mi_queue_item.dart
@HiveType(typeId: 63)
class MiQueueItem with QueueItemMixin {
  @HiveField(0)
  final String localId;

  @HiveField(1)
  @override
  final QueueStatus status;

  @HiveField(2)
  @override
  final int attemptCount;

  // ... más campos
}
```

2. **Crear processor:**

```dart
// lib/infra/sync/queue/processors/mi_processor.dart
class MiProcessor extends BaseQueueProcessor<MiQueueItem> {
  MiProcessor({required SupabaseClient supabase, required super.logger})
      : _supabase = supabase,
        super(
          id: 'mi_processor',
          priority: 4,
          boxName: HiveBoxes.miQueue,
          hiveTypeId: 63,
        );

  // Implementar métodos abstractos...
}
```

3. **Registrar en Hive:**

```dart
// lib/infra/storage/hive_boxes.dart
static const miQueue = 'mi_queue';

static Future<void> registerAdapters() async {
  Hive.registerAdapter(MiQueueItemAdapter());
}
```

4. **Registrar en orchestrator:**

```dart
orchestrator.register(MiProcessor(supabase: client, logger: logger));
```

## Testing

### Unit Tests para Processor

```dart
test('[QUEUE] Mi processor maneja duplicados como éxito', () async {
  final mockSupabase = MockSupabaseClient();
  when(mockSupabase.insert(...))
      .thenThrow(PostgrestException(code: '23505', message: 'duplicate'));

  final processor = MiProcessor(supabase: mockSupabase, logger: mockLogger);
  final result = await processor.processItem(item);

  expect(result, isA<ProcessSuccess>());
  expect((result as ProcessSuccess).alreadyExisted, isTrue);
});
```

### Integration Tests con Hive

```dart
test('[QUEUE] Items persisten entre sesiones', () async {
  // Crear item
  await processor.enqueue(item);
  await processor.close();

  // Simular reinicio de app
  final newProcessor = MiProcessor(...);
  await newProcessor.init();

  final pending = newProcessor.getPendingItems(newProcessor.box!);
  expect(pending, hasLength(1));
});
```

## Métricas y Observabilidad

El orchestrator expone estadísticas:

```dart
final stats = orchestrator.getStats();
// {
//   'visita': { 'processed': 10, 'failed': 1, 'retrying': 2 },
//   'notification': { 'processed': 50, 'failed': 0, 'retrying': 0 },
// }
```

Logs estructurados con contexto:

```dart
logger.info('Item procesado', ctx: {
  'processor': 'visita',
  'localId': item.localId,
  'attemptCount': item.attemptCount,
  'duration_ms': elapsed,
});
```

## Consideraciones de Rendimiento

1. **Batch processing**: Procesar múltiples items por ciclo
2. **Priorización**: Colas críticas primero (menor priority)
3. **Rate limiting**: No saturar red con muchos requests simultáneos
4. **Jitter**: Evitar thundering herd en retry masivos

## Referencias

- [base_queue_processor.dart](../lib/infra/sync/queue/base_queue_processor.dart)
- [queue_retry_policy.dart](../lib/infra/sync/queue/queue_retry_policy.dart)
- [queue_orchestrator.dart](../lib/infra/sync/queue/queue_orchestrator.dart)
