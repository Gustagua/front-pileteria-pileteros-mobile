# GPG Mobile - Pipeline de Reportes

> **Obsoleto (SYNC-40, mobile#44).** Este documento describe la cola vieja y el worker de Workmanager, que ya se retiraron: hoy la cola es una sola, la del motor de sincronización ([`cableado-del-motor.md`](./cableado-del-motor.md), [`almacen-hive.md`](./almacen-hive.md), [`subidor-de-fotos.md`](./subidor-de-fotos.md)). Se conserva por su historia; su reescritura es SYNC-45.

> **Versión**: 2.0 (Consolidación WorkManager)
> **Última actualización**: 25/01/2026

Pipeline completo para el ciclo de vida de un reporte: draft → cola → upload → submit → disponibilidad remota.

> **Importante**: El procesamiento de cola se maneja EXCLUSIVAMENTE por WorkManager
> (`BackgroundSyncService`), eliminando race conditions y permitiendo uploads con app cerrada.
> Ver [upload-system.md](upload-system.md) para detalles de implementación.

---

## 1. Representaciones del Reporte

El reporte tiene múltiples representaciones según su estado:

| Tipo | Descripción | Mutabilidad | Almacenamiento |
|------|-------------|-------------|----------------|
| `ReportDraft` | Estado offline, en progreso | Mutable | Hive cifrado |
| `ReportUploadPayload` | Snapshot final para envío | Inmutable | Cola Hive (serializado) |
| `QueueItem` | Estado en cola de subida | Mutable | Hive cifrado |
| `ReportSummary` | Versión ligera para listados | Inmutable | Solo remoto (RF5) |
| `ReportDetailRaw` | DTO remoto completo | Inmutable | Temporal |
| `ReportDetail` | Raw + catálogos resueltos | Inmutable | LRU cache |

---

## 2. Arquitectura de Upload

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    PROCESADOR ÚNICO: WorkManager                         │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  BackgroundSyncService                                                   │
│  ├── _callbackDispatcher()      → Entry point del isolate              │
│  ├── _processReportUploadTask() → Procesa cola completa                │
│  ├── _processItem()             → Procesa un item individual           │
│  └── _processDraftCleanupTask() → Limpieza diaria de drafts            │
│                                                                          │
│  Módulos auxiliares:                                                     │
│  ├── ImageUploader              → Subida con clasificación de errores  │
│  ├── ConnectivityWaiter         → Espera conexión con backoff          │
│  └── _WorkerNotifications       → Notificaciones desde isolate         │
│                                                                          │
│  QueueRepository (NO procesa, solo encola)                              │
│  ├── enqueue()                  → Serializa draft + agenda WorkManager │
│  ├── retry()                    → Reagenda procesamiento               │
│  └── getQueueItems()            → Solo consultas                       │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 3. Flujo Draft → Submit

```
┌──────────────────────────────────────────────────────────────────────────┐
│                           FLUJO DE CREACIÓN                               │
├──────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  ┌─────────┐   ┌─────────────┐   ┌──────────────┐   ┌────────────────┐  │
│  │  UI     │──►│ CreateDraft │──►│ UpdateDraft  │──►│ FinalizeDraft  │  │
│  │  Form   │   │  UseCase    │   │  UseCase     │   │  UseCase       │  │
│  └─────────┘   └─────────────┘   └──────────────┘   └───────┬────────┘  │
│                                                              │           │
│                                                              ▼           │
│                                                    ┌─────────────────┐   │
│                                                    │ Validar         │   │
│                                                    │ → status=complete│   │
│                                                    │ → Enqueue       │   │
│                                                    └────────┬────────┘   │
│                                                              │           │
└──────────────────────────────────────────────────────────────┼───────────┘
                                                               │
                            scheduleImmediateSync()            │
                                                               ▼
┌──────────────────────────────────────────────────────────────────────────┐
│                      FLUJO DE SUBIDA (WorkManager - Isolate)             │
├──────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  ┌─────────┐   ┌─────────────┐   ┌──────────────┐   ┌────────────────┐  │
│  │ Wait    │──►│ Upload      │──►│ Submit via   │──►│ Mark Done +    │  │
│  │ Connect │   │ Images (R2) │   │ RPC atómica  │   │ Delete Images  │  │
│  └─────────┘   └─────────────┘   └──────────────┘   └────────────────┘  │
│       │               │                                      │           │
│       │ Timeout       │ Error transitorio                    │           │
│       ▼               ▼                                      ▼           │
│  ┌─────────┐   ┌─────────────┐                      ┌────────────────┐  │
│  │ return  │   │ status=     │                      │ Notificación:  │  │
│  │ false   │   │ retrying    │                      │ "X enviados"   │  │
│  └─────────┘   └─────────────┘                      └────────────────┘  │
│       │                                                                  │
│       └────► WorkManager reintenta automáticamente                      │
│                                                                          │
└──────────────────────────────────────────────────────────────────────────┘
```

---

## 4. Estados del Draft

```dart
enum DraftStatus {
  empty,       // Recién creado, sin datos
  inProgress,  // Editando, tiene datos
  complete,    // Validado, listo para encolar / encolado
  @Deprecated('Use complete instead')
  submitted,   // Mantenido para compatibilidad Hive
}
```

> **Cambio v2.0**: El draft pasa a `complete` al encolar (no `submitted`).
> El estado de envío real se maneja en `QueueItemStatus`, no en el draft.

---

## 5. Estados del QueueItem

```dart
enum QueueItemStatus {
  pending,     // En cola, esperando procesamiento
  uploading,   // Subiendo ahora mismo (imágenes o reporte)
  retrying,    // Falló, esperando próximo intento (nextRetryAt)
  completed,   // Subido exitosamente
  failed,      // Falló permanentemente (error definitivo o max retries)
}
```

---

## 6. Estructura Hive

### Box: `report_drafts_box` (cifrada)

```dart
class ReportDraftModel {
  final String localId;
  final DraftStatus status;
  final String piscinaId;
  final String cuentaId;
  final List<DraftMedicionItem> mediciones;
  final List<DraftTareaItem> tareas;
  final List<DraftProductoItem> productos;
  final List<String> fotosPaths;    // Paths locales
  final String? observacionGeneral;
  final DateTime createdAt;
  final DateTime updatedAt;
}
```

> **Nota**: `pileteroId` no se almacena. Se establece en servidor via `auth.uid()`.

### Box: `report_queue_modular_box` (cifrada)

```dart
class ReportQueueItem {
  final String id;               // 'queue_<timestamp>'
  final String localId;          // ID del reporte local
  final String payload;          // JSON serializado de ReportUploadPayload
  final QueueStatus status;
  final int retryCount;
  final int maxRetries;          // Default: 10
  final DateTime? nextRetryAt;   // Para status=retrying
  final DateTime? lastAttemptAt;
  final String? errorMessage;
  final String? remoteId;        // ID del servidor cuando completed
  final DateTime createdAt;
}
```

---

## 7. Serialización del Payload

Al encolar, el draft se serializa completamente en el `QueueItem.payload`:

```dart
class ReportUploadPayload {
  final String localId;
  final String piscinaId;
  final String cuentaId;
  final DateTime fechaVisita;
  final List<PayloadMedicion> mediciones;
  final List<PayloadTarea> tareas;
  final List<PayloadProducto> productos;
  final List<String> fotosPaths;    // Paths locales (se subirán a R2)
  final String? observacionGeneral;
  final String? estadoPiscina;

  String serialize() => jsonEncode(toJson());
  static ReportUploadPayload deserialize(String json) => ...;
}
```

> **Importante**: El payload es INMUTABLE una vez serializado. El worker
> deserializa y procesa sin depender del draft original.

---

## 8. Reintentos y Backoff

## 8. Reintentos y Backoff

### Política de Reintentos (Report Submissions)

```dart
// Backoff para submit de reportes (en BackgroundSyncService)
const _retryDelays = [30, 60, 120, 240, 300]; // segundos

Duration _getRetryDelay(int retryCount) {
  if (retryCount >= _retryDelays.length) {
    return Duration(seconds: _retryDelays.last); // cap 5 min
  }
  return Duration(seconds: _retryDelays[retryCount]);
}
```

### Espera de Conectividad (ConnectivityWaiter)

```dart
// Backoff para esperar conexión
const baseDelay = Duration(seconds: 10);
const maxDelay = Duration(seconds: 60);
const multiplier = 1.5;
const jitterPercent = 0.3;  // ±30%
const timeout = Duration(minutes: 5);
```

### Clasificación de Errores

| Error | Clasificación | Acción |
|-------|---------------|--------|
| Sin conexión | `TransientError` | WorkManager reintenta |
| Timeout conexión | `TransientError` | WorkManager reintenta |
| 401 Unauthorized | `AuthFailure` | Refresh JWT, reintentar |
| 409 Conflict | **Éxito** | Idempotente: ya existe |
| 400 Bad Request | `PermanentError` | Marcar failed |
| 5xx Server Error | `TransientError` | Retry con backoff |

### Errores de Imágenes (ImageUploader)

> **Regla superada (20/12/2026)**: «error permanente = saltar la imagen y seguir» ya no es la regla. Una foto nunca se omite en silencio: queda **inválida y visible**, con su reporte en «necesita atención», y el piletero puede volver a sacarla o **descartarla con constancia**. Ver `docs-organizacion` (`docs/decisiones/ADR-006` punto 6, `ADR-007` y `docs/contrato-sync.md`) y [upload-system.md](upload-system.md#41-clasificación-de-errores). La tabla describe lo que hace hoy el código; el motor nuevo ([#31](http://localhost:3000/Gustagua/front-pileteria-pileteros-mobile/issues/31)) lo reemplaza.

| Error | Clasificación | Acción |
|-------|---------------|--------|
| Archivo no existe | `Permanent` | Hoy: skip imagen, continuar (superado) |
| Archivo corrupto/vacío | `Permanent` | Hoy: skip imagen, continuar (superado) |
| Network timeout | `Transient` | Abort ALL, retry todo |
| Storage permission | `Permanent` | Hoy: skip imagen, continuar (superado) |
| 5xx Server Error | `Transient` | Abort ALL, retry todo |

> **Diferencia clave (hoy)**: Errores transitorios en imágenes abortan TODAS las
> imágenes y reintentan. Errores permanentes solo saltan ESA imagen (regla
> superada: ver la nota de arriba).

---

## 9. Idempotencia

Cada payload incluye `client_local_id` para garantizar idempotencia:

```dart
class ReportUploadPayload {
  final String localId;  // UUID generado al crear draft (= client_local_id)
  // ...
}
```

La RPC `submit_reporte` en Supabase detecta duplicados:

```sql
-- Primero busca existente
SELECT idreporte INTO existing_id
FROM pileteria.reportes
WHERE client_local_id = p_client_local_id;

IF existing_id IS NOT NULL THEN
  -- Ya existe: retornar ID (409 Conflict en HTTP)
  RETURN jsonb_build_object('idreporte', existing_id);
END IF;
```

**En el cliente**, 409 se trata como éxito:
```dart
} on PostgrestException catch (e) {
  if (e.code == '409') {
    // Idempotente: ya se subió antes
    final remoteId = e.details?['idreporte'];
    await _markCompleted(item, remoteId);
    return true;
  }
}
```

---

## 10. Configuración WorkManager

```dart
// En BackgroundSyncService.initialize()
await Workmanager().initialize(
  _callbackDispatcher,
  isInDebugMode: kDebugMode,
);

// Tarea periódica (backup cada 15 min)
await Workmanager().registerPeriodicTask(
  taskNamePeriodic,           // 'periodic_report_upload'
  taskNamePeriodic,
  frequency: const Duration(minutes: 15),
  constraints: Constraints(
    networkType: NetworkType.connected,
    requiresBatteryNotLow: true,
  ),
  backoffPolicy: BackoffPolicy.exponential,
  initialDelay: const Duration(seconds: 30),
);
```

**Tarea inmediata** (al encolar):
```dart
// En scheduleImmediateSync()
await Workmanager().registerOneOffTask(
  'immediate_upload_${DateTime.now().millisecondsSinceEpoch}',
  taskNameOneOff,            // 'one_off_report_upload'
  initialDelay: const Duration(seconds: 5),
  constraints: Constraints(networkType: NetworkType.connected),
  backoffPolicy: BackoffPolicy.exponential,
);
```

---

## 11. Métricas del Pipeline

| Métrica | Descripción | Umbral |
|---------|-------------|--------|
| `report_enqueue_total` | Reportes encolados | - |
| `report_queue_length` | Tamaño actual de cola | Alerta si > 10 |
| `report_upload_success_total` | Subidas exitosas | - |
| `report_upload_retry_total{reason}` | Reintentos por motivo | - |
| `report_submit_duration_ms` | Latencia de submit RPC | p95 < 5000ms |
| `image_upload_duration_ms` | Latencia por imagen | p95 < 30000ms |
| `draft_to_submit_latency_ms` | Tiempo finalizar → submit OK | - |

---

## 12. Limpieza de Drafts

Worker diario (`_processDraftCleanupTask`):

```dart
Future<bool> _processDraftCleanupTask() async {
  final drafts = await draftRepo.getAll();
  final now = DateTime.now();
  
  for (final draft in drafts) {
    // Limpiar drafts completados con más de 24h
    if (draft.status == DraftStatus.complete) {
      // Verificar si está en cola como completed
      final queueItem = await queueRepo.findByLocalId(draft.localId);
      if (queueItem?.status == QueueItemStatus.completed &&
          queueItem!.lastAttemptAt!.isBefore(now.subtract(Duration(hours: 24)))) {
        await draftRepo.delete(draft.localId);
        await queueRepo.delete(queueItem.id);
      }
    }
    
    // Limpiar drafts empty/inProgress con más de 30 días
    if ((draft.status == DraftStatus.empty || 
         draft.status == DraftStatus.inProgress) &&
        draft.updatedAt.isBefore(now.subtract(Duration(days: 30)))) {
      await draftRepo.delete(draft.localId);
    }
  }
  
  return true;
}
```

---

## 13. Referencias

- [upload-system.md](upload-system.md) - Implementación detallada del sistema
- [retry-system.md](retry-system.md) - Sistema de reintentos y backoff
- [offline-storage.md](offline-storage.md) - Almacenamiento local Hive
      }
