# Cambio de vía de los reportes y sus fotos (SYNC-26)

Mobile#42. Cubre D-01 (el único procesador era una tarea de fondo), D-03 (dos procesos escribían los mismos archivos de Hive), D-11 (el «worker token» y la rotación del token de sesión), D-12 (pasar de borrador a cola no era atómico), D-19 (las horas viajaban sin zona) y D-28 (el mapeo «id local → id del servidor» no se podía leer; el reporte ahora lleva su `client_local_id` como id).

Decisiones de Cristian que mandan sobre el informe (`sync-mobile.md` §5.13):

- **18/12/2026, «Usuarios hoy»**: no hay nadie usando la app, así que **no se migran los ítems de la cola vieja**, no se consulta al servidor por «reportes migrados» y no se mantiene compatibilidad. Lo que haya quedado en `report_queue_modular_box` no se envía ni se toca (lo retira #44).
- **18/12/2026, «Rep. y fotos»**: **primero el reporte y después las fotos**. Cada foto espera a su reporte, y el reporte declara los ids de sus fotos para que la web muestre «faltan N fotos».
- **Orquestador, 21/12/2026**: P1, el aviso cuando el almacén del motor se aparta; P2, la reconciliación de los borradores con el almacén.

## Qué cambió

- Enviar un reporte (`ReportRepositoryImpl.submitReporte`) encola en el motor nuevo el reporte y todas sus fotos, **en una sola escritura**, por `ReportJobEnqueuer` (`lib/infra/sync/jobs/report_job_enqueuer.dart`) a través de `JobQueueRepository` (`lib/data/repositories/job_queue_repository.dart`). **Primero se guardan los trabajos y después se marca el borrador** (`enqueueThenMarkComplete`, D-12).
- El worker de fondo **ya no registra** ningún procesador y su punto de entrada (`_callbackDispatcher`, mismo nombre) **es inerte**: devuelve «listo» sin abrir Hive. Al arrancar se **cancelan todas las tareas de Workmanager** que dejó una versión anterior (`BackgroundSyncService.retireLegacyTasks`). Ya no se registra la subida periódica, la inmediata ni la limpieza de borradores.
- La cola vieja de reportes (`report_queue_modular_box`) **deja de escribirse**. El box sigue abierto en la app solo de lectura, para que el barrido de fotos sepa qué archivos nombra un ítem viejo (T-25). `ReportProcessor` y `QueueRepositoryImpl` quedan marcados como retirados hasta #44.
- «Reintentar» (Ajustes, «Cola de Envío») y «Sincronizar» ya no programan una tarea: le piden un ciclo al motor (`BackgroundSyncService.scheduleImmediateSync`).
- Los reportes pendientes cuentan, con su dueño, para cerrar sesión (cierra la pendiente P4 de #35: la cola vieja no tenía dueño).
- Ya no se presta el token de sesión a un proceso de fondo (`handOffSessionToWorker` deja de llamarse) y se saca la notificación «pendientes» del worker al salir de la app: lo que muestra el avance es el servicio en primer plano de Android (#70) y el aviso de iOS (#71).

## Los trabajos

| Campo | Reporte | Foto |
|---|---|---|
| `id` | la clave local del borrador (`<piscina>_<ms>`): es el `client_local_id` que viaja al servidor | UUID v5 de `<id del reporte>/<ruta relativa>`: estable, así un reintento, una reconciliación o un doble toque llegan al mismo id (`foto_id` de `sign-upload` v3) |
| `type` / carril | `report` / datos | `photo` / fotos |
| `group` | el id del reporte | el id del reporte |
| `dependsOn` | nada | el reporte (primero el reporte) |
| `ownerId` | el usuario de la sesión | ídem |
| `payload` | los parámetros de `pileteria.submit_reporte_v2` (`p_*`); `p_realizado_en` **en UTC con zona**; `p_fotos` = ids de las fotos | `PhotoJobPayload`: `fotoId`, `reporteLocalId`, `ruta` **relativa** a la carpeta de documentos, `bytes`, `tipo` |

- **Hora (D-19)**: `p_realizado_en` viaja como `timestamptz` en UTC (`...Z`). El transporte agrega `p_client_local_id` con el id del trabajo.
- **Rutas (D-27)**: las fotos del borrador están guardadas con ruta absoluta; el trabajo guarda la relativa (`report_photos/<archivo>`). Si el contenedor de iOS cambió de lugar desde que se sacó la foto, la ruta se rearma desde `report_photos/<archivo>`.
- **Doble toque o doble envío**: los ids salen del borrador, así que encolar dos veces deja los mismos trabajos.

## Qué pasa cuando falla

- **Foto cuyo archivo ya no está (o está vacío) al enviar** (decisión del orquestador, 21/12/2026, por «Foto dañada» y «Rep. y fotos» de Cristian): el envío se frena y la pantalla le pregunta al piletero (`missing_photos_dialog.dart`): **«Volver a sacarla»** (quita esa foto del reporte para que saque otra) o **«Enviar sin esa foto»**. Con la segunda, el reporte declara el id de esa foto y un trabajo la **descarta con constancia** (`sign-upload` `accion: "descartar"`): el supervisor ve «1 foto no se pudo enviar». Nunca en silencio. Cerrar el aviso sin elegir deja el reporte sin enviar y el borrador como está. El archivo se mide en la carpeta de documentos **de hoy** (la ruta relativa resuelta), no en la ruta absoluta vieja del borrador (D-27). Al **reparar** un envío perdido la foto sin archivo no frena nada: se encola con 0 bytes, queda inválida y visible, y el reporte sale.
- **El motor no arrancó o el almacén falla al guardar**: «No se pudo preparar el envío del reporte. Tu borrador sigue guardado: intentá enviarlo de nuevo.» El borrador no se toca y no queda nada a medias.
- **Sin red / 5xx / tiempo agotado / conflicto de la base**: el reporte queda pendiente y reintenta con espera creciente, **sin límite de intentos**. Sus fotos esperan.
- **Rechazo definitivo** (`pileta_no_asignada`, `producto_inexistente`, `tarea_inexistente`, `dato_repetido`, `valor_fuera_de_rango`): el reporte queda `inválido`, visible, con «Reintentar» y «Descartar». Sus fotos esperan. Una foto rechazada no frena al reporte ni a las otras fotos.
- **Sesión vencida**: el motor se detiene hasta que haya sesión; nada se envía a nombre de otro usuario.
- **Dónde se ve y se reintenta**: «Cola de Envío» en Ajustes (lee `JobQueueRepository`; un reporte con una foto rechazada figura como fallido, con su motivo). La pantalla «Sincronización» (`SyncView`, #72) se abre desde «Cola de Envío», desde el indicador de Home y desde el aviso de cierre de sesión (M-39b, mobile#73, `pantalla-sincronizacion.md`); la lista de reportes muestra el estado real de cada reporte encolado.

## Reconciliación de los borradores con el almacén (T-09, P2)

`ReportReconciler` (`lib/infra/sync/jobs/report_reconciler.dart`) corre al arrancar con sesión y al iniciar sesión. Compara por los ids y repara solo los reportes **del usuario de la sesión**:

1. **Hay trabajo y el borrador no está marcado** (la app murió entre los dos pasos): se completa la marca. El reporte salía igual.
2. **El borrador está marcado, el trabajo falta** (el box del almacén se apartó): si **este usuario lo encoló**, no está confirmado y no fue descartado, se vuelve a encolar desde el borrador. Como los ids salen del borrador, no se duplica nada: el servidor responde «ya estaba» y, si una foto ya llegó, «ya subida». Una foto sin archivo en este caso **no frena** la reparación: se encola con 0 bytes, queda inválida y visible, y el reporte sale.

Para saber **por qué** falta un trabajo, el box de mapeos (`HiveBoxes.mappings`) guarda tres marcas (`ReportMarkers`):

| Marca | La escribe | Significa |
|---|---|---|
| `report_enqueued_<id>` | `JobQueueRepository.enqueue`, **después** de guardar los trabajos | Este usuario lo encoló con el motor nuevo. Sin ella un borrador `complete` no se vuelve a encolar (puede ser de otro usuario o de la cola vieja) |
| `report_<id>` | la limpieza del ciclo, cuando el reporte y todas sus fotos están `done` | El servidor lo confirmó (la misma clave que ya escribía el procesador viejo) |
| `report_discarded_<id>` | `DiscardRecordingJobStore`, cuando se descarta el trabajo del reporte | El piletero lo descartó: no se vuelve a encolar |

Descartar deja constancia **venga de donde venga** (Ajustes, la pantalla «Sincronización»): la constancia se escribe en el almacén que usa el motor, no en cada pantalla.

## Aviso cuando el almacén se aparta (P1)

Si el box de trabajos no abrió (se apartó una copia) o hay entradas ilegibles, `SyncStoreNoticeStore` (`lib/infra/storage/sync_store_notice.dart`) deja una marca persistente en el box de ajustes y Home muestra un diálogo hasta que el piletero toca «Entendido» (misma forma que el aviso de borradores de #23):

> **No pudimos leer lo pendiente de envío.** Una parte de lo que la app tenía para enviar no se pudo leer. Guardamos una copia para no perder nada y volvemos a preparar el envío desde tus borradores. Si te falta algún reporte, no desinstales la app y avisá a tu supervisor.

Un archivo apartado avisa una sola vez. Las mismas entradas ilegibles (que quedan en el box sin tocar) no avisan en cada arranque: solo si cambia su cantidad.

## Limpieza que antes hacía el worker

`ReportHousekeepingTask` corre en el ciclo del motor, después de subir bien (a lo sumo cada 15 min, o ya si el piletero pide sincronizar o inicia sesión). En este orden:

1. Deja constancia (`report_<id>`) de los reportes confirmados con todas sus fotos.
2. **Barre las fotos** (`PhotoFileSweeper`, `docs/limpieza-de-fotos.md`): solo las vinculadas hace más de 72 h que ningún borrador, trabajo ni ítem de la cola vieja nombra. No corre si el almacén se abrió dañado o con entradas ilegibles (`hiveJobStoreSweepGate`).
3. **Purga** los trabajos hechos hace más de 7 días (más que las 72 h del barrido).
4. **Limpia los borradores** de más de 7 días cuyo reporte llegó o fue descartado (`cleanupOldDrafts`; antes lo hacía una tarea de fondo en otro proceso).

Un paso que falla no impide los demás ni corta el ciclo. Una foto que el servidor no informó «vinculada» deja su archivo en el teléfono: la recoge el barrido de archivos huérfanos, que no es parte de este issue.

## Pruebas

- `test/infra/sync/jobs/report_job_enqueuer_test.dart`: encolado (parámetros, UTC, ids, rutas relativas, iOS, fotos repetidas, foto sin archivo, atómico e idempotente) y de punta a punta con el motor y el transporte reales (reporte antes que fotos, red caída, rechazo, 7 caídas sin abandonar, «ya estaba», otro usuario, foto rechazada).
- `test/infra/sync/jobs/report_reconciler_test.dart`: las dos reparaciones, sin duplicar, sin resucitar lo confirmado ni lo descartado, sin enviar a nombre de otro usuario, y la constancia de lo confirmado.
- `test/infra/sync/jobs/discard_recording_job_store_test.dart`, `report_housekeeping_task_test.dart`.
- `test/data/repositories/job_queue_repository_test.dart`: la cola de reportes sobre el motor (estados combinados, reintentar, cancelar).
- `test/infra/storage/sync_store_notice_test.dart`: la marca, el aviso y su texto.
- `test/infra/sync/jobs/cambio_de_via_reportes_test.dart`: guardas por texto fuente (los archivos con Workmanager no compilan en test): el worker inerte, sin tareas nuevas, nadie escribe la cola vieja, el cableado del arranque.

## Pruebas en dispositivo (§9.6 de `sync-mobile.md`) — pendientes

Ningún test automático las cubre y hacen falta dos Android (uno de un fabricante agresivo con la batería) y un iPhone. **Hay que hacerlas antes de publicar la app** (pendiente P2 del PR):

| Escenario | Resultado esperado |
|---|---|
| Enviar un reporte con 8 fotos con buena señal | Avance visible; todo enviado; archivos locales borrados cuando las fotos quedaron vinculadas y pasó el plazo de gracia |
| Lo mismo en modo avión y después activar la red | Empieza solo al volver la red |
| Cortar la red en la foto 4 | Al volver, sigue en la foto 4 |
| Forzar el cierre de la app en la foto 4 y volver a abrir | Sigue en la foto 4; nada duplicado en el servidor |
| Android: cambiar de app y apagar la pantalla durante la subida | Sigue subiendo, con la notificación de progreso |
| Android: Atrás en la pantalla principal / cerrar desde el selector | Atrás deja la subida en segundo plano; cerrar desde el selector quita la notificación y al abrir retoma |
| iOS: salir de la app durante la subida | Termina la foto en curso o la deja pendiente; aviso «quedan N» |
| Modo de bajo consumo (iOS) / ahorro de batería (Android) | Con la app abierta, sube igual |
| Pasar de Wi-Fi a datos a mitad de una foto | Reintenta esa foto y sigue |
| Actualizar desde la versión anterior | La cola vieja queda sin enviar (decisión «Usuarios hoy»); las tareas de fondo viejas se cancelan y, si el sistema dispara una, no hace nada |
| Cerrar sesión con pendientes y entrar con otro usuario | Lo pendiente no sale con el otro usuario |
| Matar la app justo al enviar y volver a abrir | O el reporte está en «Cola de Envío», o el borrador sigue sin marcar y se puede enviar de nuevo; nunca un reporte perdido |
