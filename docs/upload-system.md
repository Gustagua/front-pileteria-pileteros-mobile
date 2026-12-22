# GPG Mobile - Sistema de Upload de Reportes

> **Obsoleto (SYNC-40, mobile#44).** Este documento describe la cola vieja y el worker de Workmanager, que ya se retiraron: hoy la cola es una sola, la del motor de sincronización ([`cableado-del-motor.md`](./cableado-del-motor.md), [`almacen-hive.md`](./almacen-hive.md), [`subidor-de-fotos.md`](./subidor-de-fotos.md)). Se conserva por su historia; su reescritura es SYNC-45.

> **Versión**: 2.0 (Consolidación WorkManager)
> **Última actualización**: 25/01/2026

Documentación detallada del sistema de upload de reportes, que funciona tanto con la app abierta como cerrada.

---

## 1. Arquitectura Consolidada

El sistema usa **un único procesador** (WorkManager) para evitar race conditions:

```
┌─────────────────────────────────────────────────────────────────────────┐
│                         ARQUITECTURA ACTUAL                              │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  BackgroundSyncService (WorkManager)                            │    │
│  │  ═══════════════════════════════════════════════════════════    │    │
│  │  • ÚNICO PROCESADOR de la cola de uploads                       │    │
│  │  • Corre en isolate separado                                    │    │
│  │  • Funciona con app ABIERTA y CERRADA                          │    │
│  │  • Tareas periódicas (15 min) + inmediatas (on-demand)         │    │
│  │                                                                  │    │
│  │  Usa:                                                            │    │
│  │  ├── ImageUploader (subida de imágenes con clasificación)      │    │
│  │  ├── ConnectivityWaiter (espera conexión con backoff)          │    │
│  │  ├── _WorkerNotifications (notificaciones desde isolate)       │    │
│  │  └── WorkerSupabaseClient (auth en isolate)                    │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                          ▲                                               │
│                          │ scheduleImmediateSync()                       │
│  ┌───────────────────────┴─────────────────────────────────────────┐    │
│  │  QueueRepositoryImpl                                            │    │
│  │  ═══════════════════════════════════════════════════════════    │    │
│  │  Solo maneja:                                                    │    │
│  │  ├── enqueue(reporteId) → serializa draft → agenda WorkManager │    │
│  │  ├── getQueueItems(), getPendingItems() → consultas            │    │
│  │  ├── retry(queueItemId) → reagenda WorkManager                 │    │
│  │  ├── cancel(queueItemId) → elimina de cola                     │    │
│  │  └── clearCompleted() → limpia completados                     │    │
│  │                                                                  │    │
│  │  NO procesa nada - delega todo a WorkManager                    │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

### ¿Por qué esta arquitectura?

**Antes** (3 procesadores = race conditions):
- `QueueRepositoryImpl.processAll()` - Foreground, llamado por UI
- `UploadQueueWorker` - Foreground, timer cada 30s
- `_callbackDispatcher` - Background vía WorkManager

**Ahora** (1 procesador = sin race conditions):
- Solo `_callbackDispatcher` (WorkManager) procesa la cola
- Funciona con app abierta Y cerrada
- `QueueRepository.enqueue()` agenda procesamiento inmediato

---

## 2. Bootstrap del Worker

### 2.1. Inicialización en App

```dart
// AppInitializationService._startBackgroundServices()
void _startBackgroundServices(List<int> encKey) {
  // 1. Registrar tarea inicial one-off
  Workmanager().registerOneOffTask(
    WorkmanagerIds.initialUpload,
    WorkmanagerIds.reportUploadTask,
    inputData: {...},
    constraints: Constraints(networkType: NetworkType.connected),
  );
}
```

### 2.2. Callback Dispatcher

El worker corre en un **isolate separado** y debe reinicializar todas las dependencias:

```dart
@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      // 1. Inicializar Hive para este isolate
      await Hive.initFlutter();
      _registerHiveAdapters();  // Registrar TODOS los adapters

      // 2. Despachar según tipo de tarea
      switch (taskName) {
        case WorkmanagerIds.reportUploadTask:
          return await _processReportUploadTask();
        case WorkmanagerIds.draftCleanupTask:
          return await _processDraftCleanupTask();
        default:
          // Tareas _immediate son también uploads
          if (taskName.startsWith(WorkmanagerIds.reportUploadTask)) {
            return await _processReportUploadTask();
          }
          return true;
      }
    } finally {
      await WorkerSupabaseClient.close();
      await Hive.close();
    }
  });
}
```

### 2.3. Adapters Requeridos en Worker

El worker DEBE registrar los mismos adapters que la app principal:

```dart
void _registerHiveAdapters() {
  if (!Hive.isAdapterRegistered(10)) Hive.registerAdapter(ReportDraftModelAdapter());
  if (!Hive.isAdapterRegistered(11)) Hive.registerAdapter(DraftPropiedadItemAdapter());
  if (!Hive.isAdapterRegistered(12)) Hive.registerAdapter(DraftTareaItemAdapter());
  if (!Hive.isAdapterRegistered(13)) Hive.registerAdapter(DraftProductoItemAdapter());
  if (!Hive.isAdapterRegistered(14)) Hive.registerAdapter(DraftMedicionItemAdapter());
  if (!Hive.isAdapterRegistered(19)) Hive.registerAdapter(DraftStatusAdapter());
  if (!Hive.isAdapterRegistered(64)) Hive.registerAdapter(QueueStatusAdapter());
  if (!Hive.isAdapterRegistered(60)) Hive.registerAdapter(VisitaQueueItemAdapter());
  if (!Hive.isAdapterRegistered(61)) Hive.registerAdapter(StockUsageQueueItemAdapter());
  if (!Hive.isAdapterRegistered(62)) Hive.registerAdapter(NotificationRetryItemAdapter());
  if (!Hive.isAdapterRegistered(69)) Hive.registerAdapter(AddProductQueueItemAdapter());
  if (!Hive.isAdapterRegistered(70)) Hive.registerAdapter(ReportQueueItemAdapter());
}
```

---

## 3. Flujo de Upload Completo

```
┌──────────────────────────────────────────────────────────────────────────┐
│                       FLUJO DE UPLOAD                                     │
├──────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  1. OBTENER ITEMS PENDIENTES (colas modulares)                           │
│     ┌──────────────────────────────────────────────────────┐            │
│     │  final orchestrator = QueueOrchestrator(...);         │            │
│     │  await orchestrator.initialize();                     │            │
│     │  final hasPending = await orchestrator.hasAnyPending();│            │
│     │  → Evalúa reportes, visitas, stock y notificaciones   │            │
│     └──────────────────────────────────────────────────────┘            │
│                          │                                               │
│                          ▼                                               │
│  2. ESPERAR CONEXIÓN (ConnectivityWaiter)                               │
│     ┌──────────────────────────────────────────────────────┐            │
│     │  Backoff exponencial: 10s, 15s, 22s, 33s... (cap 60s)│            │
│     │  Jitter: ±30%                                         │            │
│     │  Timeout: 5 minutos                                   │            │
│     │  Si timeout → return false (WorkManager reintenta)    │            │
│     └──────────────────────────────────────────────────────┘            │
│                          │                                               │
│                          ▼                                               │
│  3. CLIENTE SUPABASE (WorkerSupabaseClient)                             │
│     ┌──────────────────────────────────────────────────────┐            │
│     │  → Leer el access token que la app dejó al renovar   │            │
│     │  → Armar el cliente con ese token (sin red, sin auth)│            │
│     │  → NUNCA setSession() ni refreshSession(): la app es │            │
│     │    la única dueña de la sesión                       │            │
│     │  Token vencido → return true y NO sube: lo pendiente │            │
│     │  espera a que se abra la app (que pide la subida)    │            │
│     └──────────────────────────────────────────────────────┘            │
│                          │                                               │
│                          ▼                                               │
│  4. PROCESAR CADA ITEM                                                  │
│     Para cada item en pendingItems:                                      │
│     ┌──────────────────────────────────────────────────────┐            │
│     │  a. Marcar status = uploading                        │            │
│     │  b. Deserializar payload                             │            │
│     │  c. Subir imágenes (ImageUploader)                   │            │
│     │  d. Enviar via RPC submit_reporte                    │            │
│     │  e. Guardar mapeo local_id → server_id               │            │
│     │  f. Marcar status = completed                        │            │
│     │  g. Eliminar imágenes locales                        │            │
│     └──────────────────────────────────────────────────────┘            │
│                          │                                               │
│                          ▼                                               │
│  5. NOTIFICAR RESULTADO                                                 │
│     ┌──────────────────────────────────────────────────────┐            │
│     │  → Éxito: "X reportes subidos correctamente"         │            │
│     │  → Error: "X reportes fallaron"                      │            │
│     │  → Auto-cancelar notificación después de 5s          │            │
│     └──────────────────────────────────────────────────────┘            │
│                                                                          │
└──────────────────────────────────────────────────────────────────────────┘
```

---

## 4. Manejo de Imágenes (ImageUploader)

### 4.1. Clasificación de Errores

> **Regla superada (20/12/2026)**: «error definitivo = omitir la foto y seguir» ya no es la regla. Una foto nunca se omite en silencio y un reporte nunca se da por completo sin una foto que el piletero sacó: una foto que no se puede subir queda **inválida y visible**, con su reporte en «necesita atención». El piletero puede volver a sacarla o **descartarla con constancia** (el reporte muestra «1 foto no se pudo enviar»); descartar es siempre una acción suya, nunca de la app. La regla vigente está en el repo `docs-organizacion`: `docs/decisiones/ADR-006` (punto 6), `docs/decisiones/ADR-007` y `docs/contrato-sync.md` (sección 4 y clases de error de la sección 1). Lo que sigue describe lo que hace **hoy** el código; el motor nuevo ([#31](http://localhost:3000/Gustagua/front-pileteria-pileteros-mobile/issues/31)) lo reemplaza.

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    CLASIFICACIÓN DE ERRORES DE IMÁGENES                  │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  TRANSITORIOS (reintentan TODO el item):                                │
│  ├── SocketException (sin conexión)                                     │
│  ├── TimeoutException                                                    │
│  ├── HTTP 5xx (error servidor)                                          │
│  ├── HTTP 502/503/504 (gateway errors)                                  │
│  ├── HTTP 429 (rate limit)                                              │
│  ├── Mensaje contiene: "network", "connection", "timeout", "unavailable"│
│  └── Errores desconocidos (por seguridad, preferimos reintentar)        │
│                                                                          │
│  DEFINITIVOS (hoy omiten imagen; regla superada, ver nota arriba):      │
│  ├── Archivo no existe                                                   │
│  ├── Archivo vacío                                                       │
│  ├── HTTP 400/401/403 (permisos/config)                                 │
│  ├── HTTP 413 (imagen muy grande)                                       │
│  ├── HTTP 415 (formato no soportado)                                    │
│  └── HTTP 404 (bucket no encontrado)                                    │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

### 4.2. Tipos de Resultado

```dart
sealed class ImageUploadResult {
  const ImageUploadResult();
}

/// Todas OK
class ImageUploadSuccess extends ImageUploadResult {
  final List<String> urls;
}

/// Error transitorio → reintentar TODO el item
class ImageUploadTransientError extends ImageUploadResult {
  final String reason;
  final String failedPath;
}

/// Algunas fallaron definitivamente → hoy se sigue sin ellas (regla superada:
/// la foto debe quedar inválida y visible, ver la nota de la sección 4.1)
class ImageUploadPartialSuccess extends ImageUploadResult {
  final List<String> urls;
  final List<SkippedImage> skippedImages;
}
```

### 4.3. Flujo de Decisión

```dart
for (final localPath in payload.fotosPaths) {
  final result = await _uploadSingle(localPath, ...);
  
  switch (result) {
    case _SingleSuccess(:final url):
      urls.add(url);
      
    case _SingleTransient(:final reason):
      // ABORTAR y reintentar TODO el item
      return ImageUploadTransientError(reason: reason, failedPath: localPath);
      
    case _SinglePermanent(:final reason):
      // HOY: se omite la imagen y se sigue con las demás. Regla superada
      // (ver nota de 4.1): la foto debe pasar a inválida, visible, sin omitirse en silencio.
      skipped.add(SkippedImage(localPath: localPath, reason: reason));
  }
}
```

---

## 5. Manejo de Errores del Reporte

### 5.1. Clasificación por Tipo

| Error | Código | Acción |
|-------|--------|--------|
| Sin conexión | `SocketException` | Retry con backoff |
| Timeout | `TimeoutException` | Retry con backoff |
| Servidor caído | 5xx | Retry con backoff |
| Auth expirado | 401 | Refresh + retry |
| Ya existe | 409 | **ÉXITO** (idempotencia) |
| Validación | 400/422 | **FALLO PERMANENTE** |
| No encontrado | 404 | **FALLO PERMANENTE** |

### 5.2. Manejo de 409 Conflict (Idempotencia)

```dart
Future<_UploadResult> _handlePostgrestError(..., PostgrestException e) async {
  // 409 Conflict: el reporte ya existe (idempotencia)
  if (e.code == '409' || e.message.contains('already exists')) {
    final completed = item.copyWith(
      status: QueueItemStatus.completed,
      lastAttemptAt: DateTime.now(),
    );
    await queueBox.put(item.id, completed);
    return const _UploadSuccess(remoteId: 0, alreadyExists: true);
  }
  // ...
}
```

### 5.3. Backoff Exponencial

```dart
Duration _calculateBackoff(int retryCount) {
  // 30s, 60s, 120s, 240s, 300s (max 5 min)
  const baseSeconds = 30;
  final multiplier = 1 << retryCount;  // 2^retryCount
  final seconds = (baseSeconds * multiplier).clamp(30, 300);
  return Duration(seconds: seconds);
}
```

---

## 6. Manejo Sin Conexión

### 6.1. ConnectivityWaiter

```dart
class ConnectivityWaiter {
  Future<bool> waitForConnection({Duration? timeout}) async {
    final maxDuration = timeout ?? const Duration(minutes: 5);
    var totalWaited = Duration.zero;
    var attempt = 0;

    while (totalWaited < maxDuration) {
      final results = await Connectivity().checkConnectivity();
      final hasConnection = results.any((r) => r != ConnectivityResult.none);

      if (hasConnection) return true;

      // Backoff: 10s, 15s, 22s, 33s... (factor 1.5, cap 60s)
      final delay = _calculateDelay(attempt);
      await Future.delayed(delay);
      totalWaited += delay;
      attempt++;
    }

    return false;  // Timeout
  }
}
```

### 6.2. Comportamiento del Worker

```dart
final hasConnection = await ConnectivityWaiter().waitForConnection(
  timeout: const Duration(minutes: 5),
);

if (!hasConnection) {
  // No hay conexión después de 5 minutos
  // return false → WorkManager reintentará después
  await queueBox.close();
  return false;
}
```

---

## 7. Estados del Queue Item

```dart
enum QueueItemStatus {
  pending,     // Esperando ser procesado
  uploading,   // Subiendo ahora mismo
  retrying,    // Falló, esperando próximo intento
  completed,   // Subido exitosamente
  failed,      // Falló permanentemente (max retries o error permanente)
}
```

### Transiciones de Estado

```
pending ──────────► uploading ──────────► completed
    │                   │
    │                   ▼
    │              retrying ◄──────────► uploading
    │                   │
    │                   ▼
    └──────────────► failed
```

---

## 8. Notificaciones

### 8.1. Durante Upload

```dart
await _WorkerNotifications.showWaitingConnection(pendingItems.length);
// "Esperando conexión - X reportes pendientes de subir"

await _WorkerNotifications.showUploading(current, total);
// "Subiendo reportes - 2 de 5" [████░░░░░░]
```

### 8.2. Resultado Final

```dart
if (successCount > 0 && failedCount == 0) {
  await _WorkerNotifications.showSuccess(successCount);
  // "Reportes subidos correctamente - X reportes enviados"
} else if (failedCount > 0) {
  await _WorkerNotifications.showError(failedCount: failedCount);
  // "Error al subir reportes - X reportes fallaron"
}
```

---

## 9. RPC submit_reporte

### 9.1. Payload

```dart
Map<String, dynamic> _buildRpcPayload(payload, imageUrls) {
  return {
    'p_piscina_id': int.tryParse(payload.piscinaId) ?? 0,
    'p_client_local_id': payload.localId,  // Para idempotencia
    'p_estado': 'enviado',
    'p_observaciones': payload.observacionGeneral,
    'p_realizado_en': payload.fechaVisita.toIso8601String(),
    'p_mediciones': [...],
    'p_tareas': [...],
    'p_items': [...],
    'p_imagenes': imageUrls.map((url) => {'url': url}).toList(),
  };
}
```

### 9.2. Respuesta

```dart
final result = await supabase
    .schema('pileteria')
    .rpc('submit_reporte', params: rpcPayload);

// Respuesta:
// {
//   "success": true,
//   "reporte_id": 123,
//   "already_exists": false
// }
```

---

## 10. Limpieza de Drafts

Worker diario ejecuta limpieza automática:

```dart
Future<bool> _processDraftCleanupTask() async {
  final draftsBox = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
  final now = DateTime.now();

  for (final key in draftsBox.keys) {
    final draft = draftsBox.get(key);
    if (draft == null) continue;

    // Limpiar drafts completados antiguos (>7 días)
    if (draft.status == DraftStatus.complete) {
      if (now.difference(draft.createdAt).inDays > 7) {
        await draftsBox.delete(key);
      }
    }

    // Limpiar drafts vacíos antiguos (>7 días)
    if (draft.status == DraftStatus.empty) {
      if (now.difference(draft.createdAt).inDays > 7) {
        await draftsBox.delete(key);
      }
    }
  }

  return true;
}
```

---

## 11. Archivos del Sistema

| Archivo | Propósito |
|---------|-----------|
| `lib/infra/sync/background_sync_service.dart` | Worker + procesamiento (~880 líneas) |
| `lib/infra/sync/queue_worker/image_uploader.dart` | Subida de imágenes (~240 líneas) |
| `lib/infra/sync/queue_worker/connectivity_waiter.dart` | Esperar conexión (~100 líneas) |
| `lib/data/repositories/queue_repository_impl.dart` | Solo enqueue/consultas (~270 líneas) |
| `lib/infra/storage/worker_supabase_client.dart` | Auth en isolate |
| `lib/domain/repositories/queue_repository.dart` | Interfaz |

---

## 12. Métricas y Logs

### Logs del Worker

```
[GPG/Worker] Starting task: gpg_report_upload
[GPG/Worker] Found 3 pending items
[GPG/Worker] Authenticated successfully
[GPG/Worker] Success: local_abc123 -> 456 (exists: false)
[GPG/Worker] Retry later: local_def456 - Sin conexión
[GPG/Worker] Permanent failure: local_ghi789 - Validation error
[GPG/Worker] Upload complete: 1 success, 1 errors
```

### Métricas Recomendadas

| Métrica | Descripción |
|---------|-------------|
| `report_enqueue_total` | Reportes encolados |
| `report_upload_success_total` | Uploads exitosos |
| `report_upload_retry_total{reason}` | Reintentos por motivo |
| `report_upload_failed_total{reason}` | Fallos permanentes por motivo |
| `image_upload_skipped_total{reason}` | Imágenes omitidas por motivo (hoy; con la regla nueva pasan a inválidas y visibles) |
