# Sistema de Reintentos - GPG Mobile Upload Pipeline

> **Obsoleto (SYNC-40, mobile#44).** Este documento describe la cola vieja y el worker de Workmanager, que ya se retiraron: hoy la cola es una sola, la del motor de sincronización ([`cableado-del-motor.md`](./cableado-del-motor.md), [`almacen-hive.md`](./almacen-hive.md), [`subidor-de-fotos.md`](./subidor-de-fotos.md)). Se conserva por su historia; su reescritura es SYNC-45.

> **Versión**: 2.0 (Consolidación WorkManager)
> **Última actualización**: 25/01/2026

## ¿Qué es un Error 409 Conflict?

El código HTTP **409 Conflict** indica que la solicitud no pudo completarse debido a un conflicto con el estado actual del recurso en el servidor.

En el contexto de GPG Mobile:
- El usuario crea un reporte localmente con un `client_local_id` único
- Al subir, si el servidor detecta que ya existe un reporte con ese `client_local_id`, retorna 409
- **Esto es ÉXITO** en un sistema idempotente: significa que el reporte YA FUE subido previamente

### Por qué ocurre
1. Usuario envía reporte → upload exitoso
2. Conexión se corta antes de recibir confirmación
3. App no sabe que fue exitoso → reintenta
4. Servidor detecta duplicado → retorna 409
5. **La respuesta correcta es marcar como éxito**, no como error

## Arquitectura de Reintentos

```
┌─────────────────────────────────────────────────────────────────────┐
│                    CLASIFICACIÓN DE ERRORES                         │
├─────────────────────────────────────────────────────────────────────┤
│                                                                      │
│  ┌─────────────────┐        ┌─────────────────┐                     │
│  │ Errores de RED  │        │ Errores SERVIDOR│                     │
│  │ (transitorio)   │        │ (transitorio)   │                     │
│  ├─────────────────┤        ├─────────────────┤                     │
│  │ • SocketException│        │ • HTTP 5xx      │                     │
│  │ • Timeout       │        │ • Supabase caído│                     │
│  │ • Sin conexión  │        │ • R2 caído      │                     │
│  │ • DNS failure   │        │ • PostgresError │                     │
│  └────────┬────────┘        └────────┬────────┘                     │
│           │                          │                               │
│           └──────────┬───────────────┘                               │
│                      ▼                                               │
│           ┌──────────────────┐                                       │
│           │ REINTENTAR HASTA │                                       │
│           │   CONECTIVIDAD   │                                       │
│           │ (sin límite)     │                                       │
│           └──────────────────┘                                       │
│                                                                      │
│  ┌─────────────────┐        ┌─────────────────┐                     │
│  │  Error 409      │        │  Error AUTH     │                     │
│  │  Conflict       │        │  401 Expired    │                     │
│  ├─────────────────┤        ├─────────────────┤                     │
│  │ El recurso ya   │        │ Token expirado  │                     │
│  │ existe en DB    │        │                 │                     │
│  └────────┬────────┘        └────────┬────────┘                     │
│           │                          │                               │
│           ▼                          ▼                               │
│  ┌──────────────────┐       ┌──────────────────┐                    │
│  │ TRATAR COMO      │       │ REFRESH SESSION  │                    │
│  │ ÉXITO            │       │ Y REINTENTAR     │                    │
│  └──────────────────┘       └──────────────────┘                    │
│                                                                      │
│  ┌─────────────────┐        ┌─────────────────┐                     │
│  │ Error 400       │        │ Error 404       │                     │
│  │ Validation      │        │ Not Found       │                     │
│  ├─────────────────┤        ├─────────────────┤                     │
│  │ Datos inválidos │        │ Recurso no      │                     │
│  │                 │        │ existe          │                     │
│  └────────┬────────┘        └────────┬────────┘                     │
│           │                          │                               │
│           └──────────┬───────────────┘                               │
│                      ▼                                               │
│           ┌──────────────────┐                                       │
│           │ ABORTAR          │                                       │
│           │ (error permanente│                                       │
│           │ no tiene sentido │                                       │
│           │ reintentar)      │                                       │
│           └──────────────────┘                                       │
│                                                                      │
└─────────────────────────────────────────────────────────────────────┘
```

## Backoff Exponencial

```
Intento 1:  30s
Intento 2:  60s
Intento 3: 120s
Intento 4: 240s
Intento 5: 300s  ← Cap 5min
Intento N: 300s  (siempre)
```

> **Nota**: No se implementa jitter actualmente. La simplicidad se
> prioriza dado el bajo volumen esperado de usuarios concurrentes.

## Flujo de Upload

```
┌─────────────────────────────────────────────────────────────────────┐
│                      UPLOAD PIPELINE                                 │
├─────────────────────────────────────────────────────────────────────┤
│                                                                      │
│  1. SUBIR IMÁGENES A STORAGE (ImageUploader)                        │
│     ┌──────────────────────────────────────────────┐                │
│     │  Para cada imagen:                           │                │
│     │    → Subir a Supabase Storage                │                │
│     │    → Si error TRANSITORIO → REINTENTAR TODO  │                │
│     │    → Si DEFINITIVO → hoy omite (superado, ver nota)│             │
│     │    → Nombre único por timestamp              │                │
│     └──────────────────────────────────────────────┘                │
│                          │                                           │
│     Errores TRANSITORIOS (reintentan):                              │
│       • SocketException (sin conexión)                              │
│       • TimeoutException                                             │
│       • HTTP 5xx (servidor caído)                                   │
│       • HTTP 429 (rate limit)                                       │
│       • HTTP 502/503/504 (gateway errors)                           │
│       • Mensaje contiene: network, connection, timeout              │
│                                                                      │
│     Errores DEFINITIVOS (hoy omiten la imagen; regla superada,      │
│     ver la nota debajo del diagrama):                               │
│       • Archivo no existe / vacío                                   │
│       • HTTP 400/401/403 (permisos)                                 │
│       • HTTP 413 (imagen muy grande)                                │
│       • HTTP 415 (formato no soportado)                             │
│       • HTTP 404 (bucket no encontrado)                             │
│                          │                                           │
│                          ▼                                           │
│  2. SUBIR REPORTE VIA RPC ATÓMICA                                   │
│     ┌──────────────────────────────────────────────┐                │
│     │  Llamar pileteria.submit_reporte():          │                │
│     │    → Inserta reporte + mediciones + tareas   │                │
│     │    → Todo en una transacción                 │                │
│     │    → Idempotente por client_local_id         │                │
│     │  Si already_exists → TRATAR COMO ÉXITO       │                │
│     └──────────────────────────────────────────────┘                │
│                          │                                           │
│                          ▼                                           │
│  3. MARCAR COMPLETADO                                                │
│     ┌──────────────────────────────────────────────┐                │
│     │    → Guardar mapeo local_id → server_id      │                │
│     │    → Marcar item como completed              │                │
│     │    → Eliminar draft                          │                │
│     │    → Notificar UI                            │                │
│     └──────────────────────────────────────────────┘                │
│                                                                      │
└─────────────────────────────────────────────────────────────────────┘
```

> **Regla superada (20/12/2026)**: «error definitivo = notificar y omitir la imagen» ya no es la regla. Una foto nunca se omite en silencio: queda **inválida y visible**, con su reporte en «necesita atención», y el piletero puede volver a sacarla o **descartarla con constancia**. Ver `docs-organizacion`: `docs/decisiones/ADR-006` (punto 6), `ADR-007` y `docs/contrato-sync.md`, y la nota de la sección 4.1 de [upload-system.md](upload-system.md). Lo que muestra el diagrama es lo que hace hoy el código; el motor nuevo ([#31](http://localhost:3000/Gustagua/front-pileteria-pileteros-mobile/issues/31)) lo reemplaza.

## Archivos Implementados

| Archivo | Propósito |
|---------|-----------|
| `lib/infra/sync/background_sync_service.dart` | **Único procesador** - WorkManager + toda la lógica |
| `lib/infra/sync/image_uploader.dart` | Subida de imágenes con clasificación de errores |
| `lib/infra/sync/connectivity_waiter.dart` | Espera de conexión con backoff inteligente |
| `lib/data/repositories/queue_repository_impl.dart` | Solo encolar/consultar (NO procesa) |
| `lib/domain/repositories/queue_repository.dart` | Interfaces y payloads |

> **Nota v2.0**: Los archivos `item_processor.dart`, `upload_queue_worker.dart`,
> `worker_notifications.dart`, `worker_state.dart` y `draft_cleaner.dart` fueron
> eliminados. Toda la lógica ahora está en `BackgroundSyncService`.

## Failures y su Comportamiento

| Failure | isTransient | Acción |
|---------|-------------|--------|
| `NetworkFailure` | ✅ | Reintentar indefinidamente |
| `ServerFailure` | ✅ | Reintentar indefinidamente |
| `AuthFailure(isExpiredToken=true)` | ✅ | Refresh + reintentar |
| `AuthFailure(isExpiredToken=false)` | ❌ | Abortar |
| `ConflictFailure` | ❌ | **Tratar como ÉXITO** |
| `ValidationFailure` | ❌ | Abortar (datos inválidos) |
| `NotFoundFailure` | ❌ | Abortar (recurso no existe) |
| `UnexpectedFailure` | ✅ | Reintentar (por seguridad) |

## Ejemplo de Logs

```
INFO  [QUEUE] Processing queue item
      item_id: queue_1705789012345
      reporte_id: local_abc123
      attempt: 1

DEBUG [QUEUE] Starting item processing
DEBUG [QUEUE] Found local images: 3
DEBUG [QUEUE] Uploading image 1/3
DEBUG [QUEUE] Image uploaded: https://r2.../img1.jpg
DEBUG [QUEUE] Uploading image 2/3
WARN  [QUEUE] Image upload failed, aborting report upload
      error: Sin conexión a internet
      is_transient: true

WARN  [QUEUE] Transient failure, will retry
      item_id: queue_1705789012345
      attempt: 1
      retry_in_seconds: 32
      is_indefinite: true
      failure: Sin conexión a internet

--- 32 segundos después ---

INFO  [QUEUE] Processing queue item
      item_id: queue_1705789012345
      attempt: 2

DEBUG [QUEUE] Uploading image 1/3 (continúa desde imagen 2)
...
DEBUG [QUEUE] Uploading report to server

INFO  [QUEUE] Report uploaded successfully
      server_id: 45678
      duration_ms: 2341
      images_count: 3
```

## Integración con WorkManager

El procesamiento de cola se ejecuta **exclusivamente** desde WorkManager:

1. **One-off task**: Se agenda al encolar (`scheduleImmediateSync`)
2. **Periodic task**: Cada 15 minutos como backup

```dart
// En BackgroundSyncService
@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    // Ejecuta en isolate separado
    return await _processReportUploadTask();
  });
}
```

> **Importante**: Toda la lógica de reintentos, clasificación de errores,
> subida de imágenes y submit RPC está contenida en `BackgroundSyncService`.
> No hay múltiples workers compitiendo por la cola.

## Referencias

- [upload-system.md](upload-system.md) - Implementación completa
- [pipeline-reportes.md](pipeline-reportes.md) - Flujo general del pipeline
