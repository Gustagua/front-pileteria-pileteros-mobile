# Cableado del motor con el ciclo de vida de la app

M-31c (SYNC-22, mobile#65). Cubre D-01 y D-02 (`sync-mobile.md` §5.5): lo pendiente sube al abrir la app, al volver a primer plano y al recuperar la red, sin esperar a una tarea del sistema. El motor es el de `packages/sync_engine`; acá solo se arma y se conecta.

**El motor lleva todo lo que sube la app**: los reportes con sus fotos (#42, ver `cambio-de-via-reportes.md`), los productos agregados a un reporte (#33, ver `cambio-de-via-productos.md`) y las visitas (#34, ver `cambio-de-via-visitas.md`). Ya no hay tarea de fondo. Un ciclo sin nada pendiente no llama a la red.

## Quién es quién

| Pieza | Archivo | Qué hace |
|---|---|---|
| `SyncRuntime` | `lib/infra/sync/runtime/sync_runtime.dart` | Arma el motor, el puente de red y el almacén que avisa; expone `appStarted`, `appResumed`, `sessionStarted` y `appPaused`. |
| `BroadcastSyncTriggers` | `…/runtime/broadcast_sync_triggers.dart` | Los disparadores reales (`SyncTriggerPort`). |
| `EnqueueNotifyingJobStore` | `…/runtime/enqueue_notifying_job_store.dart` | Envuelve al almacén y dispara `jobEnqueued` cuando un encolado se guardó. |
| `RoutingJobTransport` | `lib/infra/sync/adapters/routing_job_transport.dart` | `photo` va al subidor de fotos; el resto, a `SupabaseJobTransport`. |
| `ServiceLocator._startSyncRuntime` | `lib/core/service_locator.dart` | Abre `HiveJobStore` y arma los adaptadores reales. Corre en `initDeferredBoxes()` (arranque en frío con sesión y después de iniciar sesión). |

## Qué dispara un ciclo

| Disparador | Quién lo dice | Motivo en el motor |
|---|---|---|
| Abrir la app con sesión (también en frío) | `main.dart`, `_handleInitComplete` | `appStarted` |
| Volver a primer plano | `main.dart`, `didChangeAppLifecycleState` | `appResumed` |
| Recuperar la red | `NetworkTriggerBridge` sobre `PluginConnectivityPort` | `networkRestored` |
| Encolar | `SyncRuntime.jobStore` (el almacén que avisa) | `jobEnqueued`, con 2 s para agrupar la ráfaga |
| Sesión iniciada o renovada | `SupabaseSessionPort` y `main.dart` tras el login | `sessionChanged` |
| Registrar la entrada o la salida de una visita | `visita_viewmodel.dart` → `SyncRequester.notifyJobEnqueued()` | `engine.trigger(jobEnqueued)`: respeta la espera de lo que falló hace poco (ADR-005, punto 2). Los pedidos del piletero (`scheduleImmediateSync`: Ajustes, «Reintentar») siguen llamando a `syncNow()`, que no espera esa espera |
| Pasar a segundo plano | `main.dart` | no es un disparo: `flush()` saca ya lo que esperaba los 2 s |

**Un ciclo a la vez**: lo garantiza el motor. Un disparo que llega durante un ciclo se anota y corre un ciclo más al terminar; no corren dos en paralelo. Los tests de `test/infra/sync/runtime/` lo comprueban con los disparadores reales (T-18).

## Para quien encole (#33, #34, #42)

- Encolá por `sl.syncRuntime!.jobStore`, no por el almacén de adentro: solo el primero despierta al motor.
- El motor y el almacén no convierten nada: el `payload` de cada tipo es el de `SupabaseJobTransport` o el de `PhotoJobPayload`.
- `sl.syncRuntime` es `null` si el motor no pudo arrancar (se loguea `sync_runtime_start_failed`); quien encola tiene que decidir qué hace en ese caso (los productos y las visitas devuelven una falla con un aviso: no se guardan en silencio). El arranque de la app no se frena.

## Decisiones de este cableado

- El box `sync_jobs_box` se abre **sin cifrar**, igual que todos los boxes de datos de la app (ver `offline-storage.md` §3).
- Un fallo al armar el motor no impide abrir la app, pero **nada se puede enviar** (no hay otra vía): enviar un reporte, agregar un producto o registrar una entrada o una salida avisa que no se pudo guardar, el borrador no se toca, y el error sale por el logger (y al reporte de errores).
- Los adaptadores de sesión y de conectividad los cierra el `ServiceLocator` en `dispose()`; el resto, el `SyncRuntime`.
- El aviso de avance (`BroadcastSyncProgress`, `lib/infra/sync/runtime/`) lo publica el motor; hoy lo lee el servicio en primer plano de Android (M-37b, `servicio-primer-plano-android.md`). La pantalla «Sincronización», el indicador de Home y el estado de las listas lo leen desde M-39b (`SyncStatusHub`, ver `pantalla-sincronizacion.md`).
- No se cablea la prórroga de iOS: M-38b.
