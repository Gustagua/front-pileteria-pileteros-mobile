# Arquitectura de la cola de sincronización - GPG Mobile

La cola de subida es **una sola**, persistente, y la saca un motor que corre en el proceso principal con la app abierta (ADR-005). El motor es un paquete de Dart puro, `packages/sync_engine`, que no importa Flutter ni nada de la app (lo verifica `test/boundaries_test.dart`); la app lo arma con adaptadores reales en `lib/infra/sync/`. Esta es la vista de conjunto; la API del paquete está en `packages/sync_engine/README.md`.

---

## 1. Visión general

```
┌───────────────────────────── app (lib/) ─────────────────────────────┐
│ pantallas / repositorios                                              │
│   │ encolan                      leen estado                          │
│   ▼                                  ▲                                │
│ enqueuers (infra/sync/jobs)      SyncStatusHub / SyncView             │
│   │                                  ▲                                │
│   ▼                                  │ SyncProgressPort               │
│ SyncRuntime ── EnqueueNotifyingJobStore ─┐                            │
└───────────────────────────────────────────┼───────────────────────────┘
                                            ▼
┌──────────────────────── packages/sync_engine ────────────────────────┐
│  SyncEngine (un ciclo a la vez)                                       │
│   ├─ JobStore ............ HiveJobStore (sync_jobs_box)               │
│   ├─ JobTransport ........ RoutingJobTransport                        │
│   │                         ├─ photo ► PhotoUploadTransport (sign-upload + PUT)
│   │                         └─ resto ► SupabaseJobTransport (RPC pileteria.*)
│   ├─ SessionPort ......... SupabaseSessionPort                        │
│   ├─ ConnectivityPort .... PluginConnectivityPort (connectivity_plus) │
│   ├─ SyncTriggerPort ..... BroadcastSyncTriggers                      │
│   ├─ SyncProgressPort .... BroadcastSyncProgress                      │
│   ├─ PhotoUploadPolicy ... WifiOnlyPhotoPolicy                        │
│   └─ SyncCycleTask[] ..... catálogos, limpieza de reportes y fotos, medición
└───────────────────────────────────────────────────────────────────────┘
```

El motor **no conoce Supabase ni R2**: lo único que sabe de afuera son los puertos.

---

## 2. El trabajo (`SyncJob`)

Cada cosa que hay que subir es un trabajo. El modelo es fijo y los nombres persistidos (`wireName`) no cambian nunca.

| Campo | Qué es |
|---|---|
| `id` | Lo genera el teléfono; es la clave de idempotencia: encolar dos veces el mismo id deja un solo trabajo |
| `type` | `report`, `photo`, `product`, `visitEntry`, `visitExit` |
| `lane` | `data` (llamadas chicas) o `photos`; por defecto el del tipo |
| `ownerId` | Usuario que lo creó: solo él lo envía |
| `sequence` | Orden de salida; la asigna el almacén, solo crece y no depende del reloj |
| `dependsOn` | Ids que tienen que estar `done` antes; se declaran al encolar |
| `state` | `pending`, `inFlight`, `done`, `invalid` |
| `attempts`, `nextAttemptAt` | Para espaciar y avisar; nunca para abandonar |
| `group`, `payload`, `lastError`, `result`, fechas | Mostrar en conjunto, el comando en JSON, el último error, lo que devolvió el servidor |

```
              encolar
                 │
                 ▼
   ┌────────► pending ──── claimReady ────► inFlight ──┬── JobDone ──────► done ──► (purga a los 7 días)
   │             ▲                                     │
   │             └──── JobRetry / JobNeedsSession ◄────┤
   │                    (espera, sin abandono)         └── JobInvalid ───► invalid ──► «Reintentar» (requeue)
   └──────────── requeue                                                        └──► «Descartar» (arrastra a sus dependientes)
```

Un `invalid` deja esperando solo a sus dependientes. La falla pasajera, la clasificación y los tiempos están en [`retry-system.md`](./retry-system.md).

---

## 3. Los puertos y sus adaptadores reales

| Puerto (paquete) | Qué hace | Adaptador real | Doble para tests |
|---|---|---|---|
| `JobStore` | La cola persistente | `HiveJobStore` (`lib/infra/sync/store/`, [`almacen-hive.md`](./almacen-hive.md)) | `InMemoryJobStore` |
| `JobTransport` | Envía un trabajo y devuelve un `JobResult` ya clasificado | `RoutingJobTransport` → `SupabaseJobTransport` y `PhotoUploadTransport` (`lib/infra/sync/adapters/`) | `FakeJobTransport` |
| `SessionPort` | Usuario actual y cambios | `SupabaseSessionPort` | `FakeSession` |
| `ConnectivityPort` | Si hay red y de qué tipo | `PluginConnectivityPort` | `FakeConnectivity` |
| `SyncTriggerPort` | Disparadores | `BroadcastSyncTriggers` | `InMemorySyncTriggers` |
| `SyncProgressPort` | Avisos de avance | `BroadcastSyncProgress` | `InMemorySyncProgress` |
| `PhotoUploadPolicy` | ¿Pueden salir fotos ahora? | `WifiOnlyPhotoPolicy` ([`fotos-solo-wifi.md`](./fotos-solo-wifi.md)) | `FakePhotoUploadPolicy` |
| `SyncCycleTask` | Algo que se hace al cerrar un ciclo | `CatalogDownloadTask`, `ReportHousekeepingTask`, `SyncMeasurementTask` | |
| `SyncClock` | Hora y esperas | `SystemClock` | `FakeClock` |

---

## 4. Quién arma y quién usa qué

| Pieza | Archivo | Qué hace |
|---|---|---|
| `SyncRuntime` | `lib/infra/sync/runtime/sync_runtime.dart` | Arma el motor, el puente de red y el almacén que avisa; expone `appStarted`, `appResumed`, `sessionStarted` y `appPaused`. Lo crea `ServiceLocator._startSyncRuntime` |
| `EnqueueNotifyingJobStore` | `…/runtime/` | Envuelve al almacén y dispara `jobEnqueued`. **Encolar siempre por `sl.syncRuntime!.jobStore`** |
| `SyncRequester` | `lib/infra/sync/sync_requester.dart` | `scheduleImmediateSync` (pedido del piletero) y `notifyJobEnqueued` desde la UI |
| Enqueuers | `lib/infra/sync/jobs/` | `ReportJobEnqueuer`, `ProductJobEnqueuer`, `VisitaJobEnqueuer`: arman los `NewJob` de cada tipo |
| `JobQueueRepository` | `lib/data/repositories/job_queue_repository.dart` | Implementa `QueueRepository` sobre el motor: el estado de un reporte combina el de sus trabajos |
| Acciones de la pantalla | `lib/infra/sync/runtime/engine_sync_actions.dart` | `syncNow`, `retry`, `discard`, `export`, `retakePhoto` ([`pantalla-sincronizacion.md`](./pantalla-sincronizacion.md)) |
| Puentes nativos | `lib/infra/sync/foreground/`, `…/background_grace/` | Servicio de Android y prórroga de iOS |

`sl.syncRuntime` es `null` si el motor no pudo arrancar; quien encola decide qué hace (productos y visitas devuelven una falla con aviso; no se guarda en silencio). El arranque de la app no se frena.

---

## 5. Cómo agregar un tipo de trabajo

1. **Tipo**: un valor nuevo en `JobType` (`packages/sync_engine/lib/src/model/job.dart`) con su `wireName` (no se cambia nunca) y su carril.
2. **Contrato**: el código y la clase de cada respuesta entran primero a `docs/contrato-sync.md` de `docs-organizacion` (ADR-007), y recién después a la RPC o la función.
3. **Transporte**: una entrada más en `SupabaseJobTransport._callFor` (qué RPC) y en `_paramsFor` (qué agrega el transporte: la clave de idempotencia y poco más). El `payload` lleva los parámetros de la RPC con sus mismos nombres (`p_*`).
4. **Clasificación**: una función `classify<Tipo>Response` en `rpc_failure_classifier.dart`. Se clasifica por código, nunca por texto; un código desconocido se reintenta.
5. **Enqueuer**: una clase en `lib/infra/sync/jobs/` que arme el `NewJob` con un **id determinístico o un UUID v7** (clave de idempotencia), el `ownerId` de la sesión, `group` y `dependsOn` si corresponde, y encole por `sl.syncRuntime!.jobStore`.
6. **Pantalla y cierre de sesión**: texto del grupo y de los motivos en `sync_texts.dart` (por código, no por `message`) y su cuenta en `PendingUploads` si debe bloquear el cierre de sesión.
7. **Tests**: del enqueuer (ids, hora UTC, doble toque, falla al guardar) y de punta a punta con el motor y el transporte reales sobre dobles (reintento tras caídas de red, rechazo definitivo, otro usuario, «ya estaba»). Los de cada `cambio_de_via_*` en `test/infra/sync/jobs/` son el modelo.

Si cambia el modelo o un contrato del paquete, se actualizan también los adaptadores ya mergeados.

---

## 6. Testing

- **El paquete** corre con `dart test`, sin emulador: `cd packages/sync_engine && dart pub get && dart analyze && dart test`. Lo corre también `bin/check.sh`, así que lo corre CI.
- **`EngineRig`** (`packages/sync_engine/test/engine/rig.dart`) arma el motor con los dobles de todos los puertos; `rig.advance` mueve el reloj y deja correr los temporizadores. `caos_test` corre 120 semillas de 60 operaciones al azar (red, 429, 401, reloj, cambio de usuario, matar la app a mitad de un envío) y, si falla, el mensaje trae la semilla para reproducirlo.
- **El almacén**: `runJobStoreContract` (en `package:sync_engine/testing.dart`) la corren `InMemoryJobStore` y `HiveJobStore`, también después de cerrar y reabrir el box.
- **La app**: `test/infra/sync/` espeja `lib/infra/sync/` (adaptadores, enqueuers, almacén, runtime, limpieza). Guardas por texto fuente (`sin_cola_vieja_test`, `cambio_de_via_*_test`) comprueban que nadie vuelva a nombrar la cola vieja.
- `test/integration/*` y `test/contrato/*` quedan fuera de `bin/check.sh` (necesitan un Supabase real); el contrato corre aparte con `bash bin/contrato.sh`.

---

## 7. Lo que era y lo que es

| Antes (retirado en SYNC-40, mobile#44) | Hoy |
|---|---|
| Workmanager: una tarea de fondo era el único procesador | El motor corre en el proceso principal con la app abierta |
| `QueueOrchestrator`, `BaseQueueProcessor`, cinco procesadores | `SyncEngine` con un `JobTransport` por tipo (`RoutingJobTransport`) |
| Un box de Hive por cola (`report_queue_modular_box`, `visita_queue_box`, `add_product_queue_box`…) | Un solo box, `sync_jobs_box`, con el JSON de cada `SyncJob` |
| `QueueItemStatus` (`pending`, `uploading`, `retrying`, `completed`, `failed`) y `QueueRetryPolicy` con tope | `JobState` (`pending`, `inFlight`, `done`, `invalid`) y `RetryBackoff` sin máximo de intentos |
| Clasificación por tipo de excepción y por texto | Clasificación por código ([`retry-system.md`](./retry-system.md)) |
| Un ítem por reporte con las fotos adentro; `ImageUploader` | Un trabajo por reporte y uno por foto, con `dependsOn` |
| Credenciales prestadas al worker (`worker_auth`, worker tokens) | La sesión la renueva solo el SDK |
| `ConnectivityWaiter` dentro del procesador | `ConnectivityPort` como disparador (`networkRestored`) |
| Notificaciones desde el worker | Avance por `SyncProgressPort`: pantalla, indicador y servicio de Android |

La lista de lo borrado y qué pasa con los boxes viejos que haya en un teléfono: [`sin-cola-vieja.md`](./sin-cola-vieja.md).
