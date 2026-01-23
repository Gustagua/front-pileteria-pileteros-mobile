# Sistema de Reintentos - GPG Mobile Upload Pipeline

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

## Backoff Exponencial con Jitter

```
Intento 1:  30s  ±3s   (27-33s)
Intento 2:  60s  ±6s   (54-66s)
Intento 3: 120s ±12s  (108-132s)
Intento 4: 240s ±24s  (216-264s)
Intento 5: 480s ±48s  (432-528s)
Intento 6: 900s ±90s  (810-990s) ← Cap 15min
Intento N: 900s ±90s  (siempre)
```

**¿Por qué jitter?**
- Evita "thundering herd" cuando muchos dispositivos reintentan al mismo tiempo
- Si 100 usuarios pierden conexión, no queremos que todos reintenten exactamente a los 30s

## Flujo de Upload (Pseudo-Transaccional)

```
┌─────────────────────────────────────────────────────────────────────┐
│                      UPLOAD PIPELINE                                 │
├─────────────────────────────────────────────────────────────────────┤
│                                                                      │
│  1. SUBIR TODAS LAS IMÁGENES A R2                                   │
│     ┌──────────────────────────────────────────────┐                │
│     │  Para cada imagen:                           │                │
│     │    → Subir a Cloudflare R2                   │                │
│     │    → Si falla → ABORTAR TODO                 │                │
│     │    → Imagen idempotente por nombre           │                │
│     └──────────────────────────────────────────────┘                │
│                          │                                           │
│                          ▼ (solo si TODAS exitosas)                 │
│  2. SUBIR REPORTE + TABLAS RELACIONADAS (transacción DB)            │
│     ┌──────────────────────────────────────────────┐                │
│     │  En una transacción:                         │                │
│     │    → INSERT reporte principal                │                │
│     │    → INSERT mediciones                       │                │
│     │    → INSERT tareas completadas               │                │
│     │    → INSERT productos usados                 │                │
│     │    → INSERT referencias a imágenes           │                │
│     │  Si 409 → TRATAR COMO ÉXITO                  │                │
│     └──────────────────────────────────────────────┘                │
│                          │                                           │
│                          ▼                                           │
│  3. MARCAR COMPLETADO                                                │
│     ┌──────────────────────────────────────────────┐                │
│     │    → Guardar mapeo local_id → server_id      │                │
│     │    → Marcar item como completed              │                │
│     │    → Notificar UI                            │                │
│     └──────────────────────────────────────────────┘                │
│                                                                      │
└─────────────────────────────────────────────────────────────────────┘
```

## Archivos Implementados

| Archivo | Propósito |
|---------|-----------|
| `lib/domain/core/result.dart` | Clases Failure con `isTransient` |
| `lib/domain/core/retry_policy.dart` | Política de reintentos |
| `lib/data/repositories/queue_repository_impl.dart` | Implementación del pipeline |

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

## Integración con Workmanager

El `QueueRepositoryImpl` es llamado por:
1. **Foreground**: Cuando el usuario está en la app
2. **Background**: Via Workmanager cada 15 minutos

Ambos usan la misma política de reintentos, asegurando consistencia.
