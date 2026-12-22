# Sin cola vieja ni tarea de fondo (SYNC-40, mobile#44)

Qué se retiró cuando el motor de sincronización quedó como la única vía de subida, y qué quedó en su lugar. Decisión de Cristian (18/12/2026, «Usuarios hoy»): no hay nadie usando la app, así que se **saltea la migración** de las colas viejas y no se espera una versión en producción.

## Qué se borró

| Qué | Dónde estaba |
|---|---|
| El servicio de Workmanager y su punto de entrada inerte | `lib/infra/sync/background_sync_service.dart` |
| El orquestador, el procesador base, los cinco procesadores y la política de reintentos viejos | `lib/infra/sync/queue/` |
| Los modelos de las colas (`ReportQueueItem`, `VisitaQueueItem`, `AddProductQueueItem`, `StockUsageQueueItem`, `NotificationRetryItem`, `QueueItemModel`) y sus adaptadores de Hive | `lib/infra/sync/queue/models/`, `lib/infra/storage/adapters/queue_item_model*` |
| El subidor de fotos viejo y su repositorio | `lib/infra/sync/queue_worker/`, `lib/data/repositories/signed_upload_image_repository.dart` y los repositorios de imágenes que lo envolvían |
| El cliente Supabase del worker y el almacén de sus credenciales | `lib/infra/storage/worker_supabase_client.dart`, `worker_auth_storage.dart` |
| `HiveConfig` (la clase; quedan los nombres en `hive_boxes.dart`), el bus de eventos, los casos de uso de sync y la política de reintentos del dominio | `lib/infra/storage/hive_config.dart`, `lib/infra/sync/sync_state_bus.dart`, `sync_events.dart`, `lib/application/usecases/sync/`, `lib/domain/core/retry_policy.dart` |
| El disparo viejo «al abrir, mirar si hay pendientes» | `lib/infra/sync/sync_trigger.dart` |
| El repositorio de notificaciones con cola de reintento, que nadie armaba | `lib/data/repositories/queued_notification_repository.dart` |
| El `workmanager` de `pubspec.yaml` y su pod de iOS | `pubspec.yaml`, `pubspec.lock`, `ios/Podfile.lock` |

## Lo nativo

- **iOS**: `Info.plist` ya no declara los modos de fondo `fetch` y `processing` ni `BGTaskSchedulerPermittedIdentifiers` (los cinco identificadores `com.gustagua.gpg.*`); queda `remote-notification` para las notificaciones push. `AppDelegate.swift` no registra Workmanager ni pide `setMinimumBackgroundFetchInterval`.
- **Android**: el manifiesto ya no declara el servicio de WorkManager (`androidx.work.impl.foreground.SystemForegroundService`) ni el permiso `SCHEDULE_EXACT_ALARM` (nadie programa notificaciones; Google Play lo trata como restringido). Quedan el servicio en primer plano de la subida (`dataSync`, #69) y los permisos que usa. Se quitaron también las reglas de ProGuard de `androidx.work`.

## Lo que queda en su lugar

- **Pedir un ciclo al motor**: `SyncRequester` (`lib/infra/sync/sync_requester.dart`) — `scheduleImmediateSync` (pedido del piletero) y `notifyJobEnqueued` (se encoló algo, respeta las esperas). Se arma en `ServiceLocator` y se lee como `sl.syncRequester`.
- **La sesión**: la renueva solo el SDK. `AuthRepositoryImpl` ya no copia los tokens a un almacén para el worker ni intenta recuperar la sesión de esa copia (`ensureValidSdkSession` mira solo el SDK).
- **Borradores**: la limpieza de borradores viejos (`cleanupOldDrafts`) da por confirmado un reporte solo por la marca `report_<id>` del box de mapeos (la que escribe la limpieza del ciclo) o porque el piletero lo descartó. El barrido de fotos nombra solo borradores y trabajos del motor.
- **Diagnóstico**: el ZIP de reportes fallidos ya no lleva la «última corrida del worker» y el estado de auth sale del SDK (`has_session`, vencimiento, usuario).

## Qué pasa con lo que ya había en un teléfono

- El box `worker_auth` (un refresh token cifrado con una clave fija) **se borra** en cada arranque (`purgeLegacyWorkerAuth`, `lib/infra/storage/legacy_worker_auth_purge.dart`).
- Los boxes de las colas viejas (`report_queue_box`, `report_queue_modular_box`, `visita_queue_box`, `add_product_queue_box`, `stock_usage_queue_box`, `notification_retry_queue_box`, `signed_queue`) **no se abren ni se borran**: si algún teléfono los tiene, quedan como archivos sin leer. Sin migración (decisión del 18/12/2026). Los `typeId` 15, 17, 18, 60, 64, 69 y 70 quedan reservados: no se reusan para otro modelo.

## Qué falta, en otros repos

- `WorkerTokenClient` vive en `lib-core`: la app ya no lo usa; borrarlo es un cambio de esa lib (y su tag).
- Las Edge Functions `issue-worker-token` / `exchange-worker-token` y las versiones viejas de `sign-upload` y `submit_reporte` son de SYNC-41 (backend-supabase#43).
- Los documentos que describen el diseño viejo (`upload-system.md`, `pipeline-reportes.md`, `retry-system.md`, `queue-architecture.md`, `arquitectura-colas-modular.md`) se reescribieron para el motor nuevo (SYNC-45, mobile#132) junto con el resto de `docs/`.
