# Arquitectura de Colas Modular (RFC superado)

> **Estado**: superado por ADR-005 (`docs-organizacion`, `docs/decisiones/ADR-005-sincronizacion-con-la-app-abierta-y-subida-visible.md`). **No describe el diseño vigente.** Se conserva como registro de qué se propuso (2 de febrero de 2026) y por qué no sigue. La arquitectura de hoy está en [`queue-architecture.md`](./queue-architecture.md).

---

## Qué proponía el RFC

Para no acoplar cada cola nueva al servicio de fondo, proponía:

- Un `QueueOrchestrator` que Workmanager invocaba y que recorría una lista de procesadores registrados, por prioridad.
- Un `QueueProcessor` por dominio (reportes, visitas, notificaciones, stock), con su propio box de Hive y su propio modelo de ítem, sobre una clase base (`BaseQueueProcessor`) para ahorrar código repetido.
- Un estado común (`QueueStatus`) y un resultado común (`ProcessResult`) por ítem, con una política de reintentos con tope.
- Un servicio de notificaciones «unificado» para que el worker (otro isolate) y la app principal no mostraran avisos duplicados, con la regla «el worker tiene prioridad».

## Por qué no sigue

La auditoría de sincronización del 18/12/2026 (ficha SYNC-10, `docs-organizacion#6`) encontró que los defectos estaban en la base de ese diseño, no en un detalle:

- **El único procesador era una tarea de fondo del sistema.** Corre cuando el sistema operativo quiere: con la app abierta no subía nada y abrirla no disparaba nada. Si la tarea moría a mitad, el trabajo quedaba «en proceso» para siempre.
- **Dos procesos escribían los mismos archivos de Hive** (la app y el isolate del worker), con credenciales prestadas al worker (los «worker tokens»).
- **Un contador de intentos con tope** terminaba abandonando trabajos, y la clasificación de errores era por tipo de excepción y por texto: un rechazo definitivo se reintentaba para siempre y un error real de una foto podía omitirla.
- **Una cola y un box por tipo**, sin dependencias entre trabajos (la salida de una visita no esperaba a su entrada, las fotos no esperaban al reporte) y sin dueño por trabajo.
- **El piletero no veía qué faltaba subir** ni por qué estaba trabado.

ADR-005 lo reemplaza por una cola única que corre en el proceso principal con la app abierta, y los ADR-006 y ADR-007 fijan el orden «primero el reporte, después las fotos» y la clasificación por código. El motor sale de portar y recortar el de Colportores (opción elegida en ADR-005), no de rescatar este diseño.

## A qué corresponde hoy cada idea

| Idea del RFC | Hoy |
|---|---|
| Orquestador sobre Workmanager | `SyncEngine` en el proceso principal, con disparadores dentro de la app ([`upload-system.md`](./upload-system.md)). Workmanager se retiró (SYNC-40, mobile#44) |
| Un procesador por dominio | Un `JobType` por dominio y un transporte que decide cómo enviar cada uno (`RoutingJobTransport`); agregar un tipo está en [`queue-architecture.md`](./queue-architecture.md), sección 5 |
| Un box y un modelo por cola | Un solo box, `sync_jobs_box`, con el JSON de cada `SyncJob` ([`almacen-hive.md`](./almacen-hive.md)) |
| `QueueStatus` y reintentos con tope | `JobState` y `RetryBackoff` sin máximo de intentos ([`retry-system.md`](./retry-system.md)) |
| `VisitaProcessor` | Entrada y salida de visita como trabajos `visitEntry` y `visitExit`, con la salida dependiendo de su entrada ([`cambio-de-via-visitas.md`](./cambio-de-via-visitas.md)) |
| `NotificationRetryProcessor` y `StockUsageProcessor` («futuro») | Nunca se armaron y sus clases y boxes se retiraron. Una cola de reintento de notificaciones no existe: las notificaciones push y las in-app tienen su propio camino ([`notifications-inapp.md`](./notifications-inapp.md)) |
| Notificaciones unificadas con prioridad del worker | No hay worker. El avance de una subida lo muestra la pantalla «Sincronización», el indicador de Home y, en Android, el servicio en primer plano ([`servicio-primer-plano-android.md`](./servicio-primer-plano-android.md)); en iOS, el aviso «quedan N fotos» ([`prorroga-ios.md`](./prorroga-ios.md)) |

### Sobre `WorkerNotificationService`

La clase `lib/infra/notifications/worker_notification_service.dart` (canal `gpg_queue_channel`) **sigue en el código**, pero ya no es el sistema de avisos de la cola:

- Hoy se inicializa al arrancar y registra el toque en una notificación de «reintentar», que pide un ciclo al motor (`sl.syncRequester.scheduleImmediateSync()`).
- Su `showProgress` y `showResult` solo los llama `UploadStatusBanner` (`lib/presentation/widgets/upload_status_banner.dart`), un widget que ninguna pantalla usa hoy.
- La «Regla de Oro» del RFC («el worker tiene prioridad») ya no aplica: no hay worker.

Es código residual, anterior al motor; retirarlo o reaprovecharlo no es parte de este documento.

## Dónde mirar

- Diseño vigente: [`queue-architecture.md`](./queue-architecture.md), [`upload-system.md`](./upload-system.md), [`retry-system.md`](./retry-system.md), [`pipeline-reportes.md`](./pipeline-reportes.md).
- Qué se borró y qué pasa con los boxes viejos que haya en un teléfono: [`sin-cola-vieja.md`](./sin-cola-vieja.md).
- Decisiones: ADR-005, ADR-006 y ADR-007 en `docs-organizacion`, y el contrato de sincronización (`docs/contrato-sync.md`).
