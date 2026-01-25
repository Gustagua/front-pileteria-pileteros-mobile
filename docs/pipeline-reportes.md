# GPG Mobile - Pipeline de Reportes

Pipeline completo para el ciclo de vida de un reporte: draft → cola → upload → submit → disponibilidad remota.

> **Simplificación**: Se eliminó el sistema de dispositivos y firmas Ed25519. La autenticación se maneja completamente con Supabase Auth.

---

## 1. Representaciones del Reporte

El reporte tiene múltiples representaciones según su estado:

| Tipo | Descripción | Mutabilidad | Almacenamiento |
|------|-------------|-------------|----------------|
| `ReportDraft` | Estado offline, en progreso | Mutable | Hive cifrado |
| `ReportUploadPayload` | Snapshot final para envío | Inmutable | Cola Hive |
| `ReportSummary` | Versión ligera para listados | Inmutable | Solo remoto (RF5) |
| `ReportDetailRaw` | DTO remoto completo | Inmutable | Temporal |
| `ReportDetail` | Raw + catálogos resueltos | Inmutable | LRU cache |

---

## 2. Puertos del Pipeline

```dart
// Domain Ports
abstract class ReportDraftRepository {
  Future<ReportDraft?> get(String localId);
  Future<void> save(ReportDraft draft);
  Future<void> delete(String localId);
  Future<List<ReportDraft>> getPending();
}

abstract class ReportUploadQueuePort {
  Future<void> enqueue(ReportUploadPayload payload);
  Future<ReportUploadPayload?> next();
  Future<void> markDone(String localId);
  Future<void> markRetry(String localId, int retryCount);
}

abstract class ReportSubmitPort {
  Future<SubmitResult> submit(ReportUploadPayload payload);
}

abstract class ImageUploadPort {
  Future<String> upload(String localPath); // Returns URL (R2)
}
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
│                                                    │ → Enqueue       │   │
│                                                    └────────┬────────┘   │
│                                                              │           │
└──────────────────────────────────────────────────────────────┼───────────┘
                                                               │
                                                               ▼
┌──────────────────────────────────────────────────────────────────────────┐
│                           FLUJO DE SUBIDA (Worker)                        │
├──────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  ┌─────────┐   ┌─────────────┐   ┌──────────────┐   ┌────────────────┐  │
│  │  Queue  │──►│ Upload      │──►│ Submit       │──►│ Mark Done +    │  │
│  │  next() │   │ Images (R2) │   │ Payload      │   │ Delete Draft   │  │
│  └─────────┘   └─────────────┘   └──────────────┘   └────────────────┘  │
│       │                                                      │           │
│       │ Error                                               │           │
│       ▼                                                      ▼           │
│  ┌─────────┐                                        ┌────────────────┐  │
│  │ Backoff │                                        │ Evento:        │  │
│  │ Retry   │                                        │ ReportSubmitted│  │
│  └─────────┘                                        └────────────────┘  │
│                                                                          │
└──────────────────────────────────────────────────────────────────────────┘
```

---

## 4. Estados del Draft

```dart
enum DraftStatus {
  empty,       // Recién creado, sin datos
  inProgress,  // Editando, tiene datos
  complete,    // Validado, listo para encolar
  submitted,   // Enviado exitosamente
}
```

> **Nota**: Los estados `uploading` y `error` se manejan en `QueueItemModel`,
> no en el draft. El draft representa datos del reporte, la cola representa
> estado de envío.

---

## 5. Estructura Hive

### Box: `report_drafts_box` (cifrada)

```dart
class ReportDraftModel {
  final String localId;
  final DraftStatus status;
  final String piscinaId;
  final String cuentaId;
  final List<DraftMedicionItem> mediciones;  // Mediciones flexibles
  final List<DraftTareaItem> tareas;         // Tareas completadas
  final List<String> fotosLocales;           // Paths locales
  final String? observacionGeneral;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int schemaVersion; // Para migraciones
}
```

> **Nota**: `pileteroId` no se almacena en el draft. Se establece
> automáticamente en el servidor via `auth.uid()` al llamar la RPC.

### Box: `report_queue_box` (cifrada)

```dart
class QueueItemModel {
  final String localId;
  final String payloadJson;      // Payload JSON
  final List<String> imagePaths;
  final int retryCount;
  final DateTime? lastAttempt;
  final String? lastError;
  final DateTime enqueuedAt;
}
```

---

## 6. Reintentos y Backoff

### Política de Reintentos

```dart
class ExponentialBackoffPolicy implements RetryPolicyPort {
  static const baseDelay = Duration(seconds: 30);
  static const maxDelay = Duration(minutes: 5);  // Max 5 minutos
  static const jitterPercent = 0.1; // ±10%

  @override
  RetryDecision decide(int retryCount, Failure failure) {
    // Clasificar error
    if (failure is PermanentFailure) {
      return RetryDecision.abort(reason: failure.message);
    }
    
    if (failure is AuthFailure) {
      return RetryDecision.refreshSession();
    }
    
    // Calcular delay con jitter
    final delay = min(
      baseDelay * pow(2, retryCount),
      maxDelay,
    );
    final jitter = delay * (Random().nextDouble() * 2 - 1) * jitterPercent;
    
    return RetryDecision.retryAfter(delay + jitter);
  }
}
```

### Clasificación de Errores

| Error | Tipo | Acción |
|-------|------|--------|
| Sin conexión | `NetworkFailure` (transient) | Retry con backoff |
| Timeout | `NetworkFailure` (transient) | Retry con backoff |
| 401 Unauthorized | `AuthFailure` | Refresh session, retry |
| 409 Conflict (mismo local_id) | `ConflictFailure` | Tratar como éxito (idempotente) |
| 400 Bad Request | `ValidationFailure` (permanent) | Abortar, marcar error |
| 500 Server Error | `ServerFailure` (transient) | Retry con backoff |

---

## 7. Idempotencia

Cada payload incluye `client_local_id` para garantizar idempotencia:

```dart
class ReportUploadPayload {
  final String clientLocalId;  // UUID generado al crear draft
  final Map<String, dynamic> reportData;
  final List<String> imageUrls; // URLs de R2 ya subidas
  final DateTime timestamp;
}
```

El endpoint de Supabase detecta duplicados por `client_local_id`:
- Si existe reporte con mismo `client_local_id` → Retorna `idreporte` existente
- Si no existe → Crea y retorna nuevo `idreporte`

> **Nota:** La autenticación se maneja vía Supabase Auth (JWT en headers), sin necesidad de firma adicional.

---

## 8. WorkManager

```dart
void configureUploadWorker() {
  Workmanager().registerPeriodicTask(
    'report-upload',
    'uploadReports',
    frequency: Duration(minutes: 15),
    constraints: Constraints(
      networkType: NetworkType.connected,
      requiresBatteryNotLow: true,
    ),
    backoffPolicy: BackoffPolicy.exponential,
    initialDelay: Duration(minutes: 1),
  );
}

// Callback
Future<bool> uploadReportsTask() async {
  final useCase = getIt<ProcessUploadQueueUseCase>();
  final result = await useCase.execute();
  return result.isSuccess;
}
```

---

## 9. Métricas del Pipeline

| Métrica | Descripción | Umbral |
|---------|-------------|--------|
| `report_enqueue_total` | Reportes encolados | - |
| `report_queue_length` | Tamaño actual de cola | Alerta si > 10 |
| `report_upload_retry_total{reason}` | Reintentos por motivo | - |
| `report_submit_duration_ms` | Latencia de submit | p95 < 5000ms |
| `report_upload_latency_ms` | Latencia total (imágenes + submit) | p95 < 120000ms |
| `draft_to_submit_latency_ms` | Tiempo finalizar → submit OK | - |
| `draft_validation_failure_total` | Drafts que fallan validación | - |

---

## 10. Limpieza de Drafts

Worker diario ejecuta `CleanDraftsUseCase`:

```dart
class CleanDraftsUseCase {
  Future<void> execute() async {
    final drafts = await draftRepo.getAll();
    
    for (final draft in drafts) {
      // Limpiar drafts submitted
      if (draft.status == DraftStatus.submitted) {
        await draftRepo.delete(draft.localId);
        continue;
      }
      
      // Limpiar drafts antiguos no iniciados
      if (draft.status == DraftStatus.notStarted &&
          draft.createdAt.isBefore(DateTime.now().subtract(Duration(days: 7)))) {
        await draftRepo.delete(draft.localId);
      }
      
      // Limpiar drafts con error permanente
      if (draft.status == DraftStatus.error &&
          draft.updatedAt.isBefore(DateTime.now().subtract(Duration(days: 30)))) {
        await draftRepo.delete(draft.localId);
      }
    }
  }
}
```
