# Cambio de vía de las visitas (SYNC-24)

Mobile#34. Cubre D-17 (la entrada hecha sin señal rompía la visita), D-18 (la salida no esperaba a su entrada) y D-29 (se abandonaban tras 5 errores que no eran de red). Decisión de Cristian (18/12/2026, «Usuarios hoy»): no hay nadie usando la app, así que **no se migran los ítems de la cola vieja**, no se emparejan las visitas que D-17 dejó con identificadores distintos (sección 5.13 de `sync-mobile.md`) y no se mantiene compatibilidad.

## Qué cambió

- La entrada y la salida (`QueuedVisitaRepository.registrarEntrada` / `registrarSalida`) se **encolan siempre** en el motor nuevo, por `VisitaJobEnqueuer` (`lib/infra/sync/jobs/visita_job_enqueuer.dart`) y el almacén que despierta al motor (`sl.syncRuntime.jobStore`). Ya no hay inserción directa en `pileteria.ingresos` desde la app: sale por la RPC `pileteria.registrar_ingreso` (backend#39).
- El worker de fondo **ya no registra** `VisitaProcessor` (`background_sync_service.dart`), en la misma versión: una visita no puede salir por las dos vías.
- La cola vieja (`visita_queue_box`) **deja de escribirse**: la app ya no abre el box ni lo cuenta como trabajo pendiente. `VisitaProcessor`, `VisitaQueueItem` y su adaptador siguen (marcados como retirados) hasta que #44 retire la cola vieja. Lo que haya quedado en el box no se envía ni se toca.
- Las visitas pendientes **cuentan para cerrar sesión** (`PendingUploads.visits`): decisión del orquestador del 21/12/2026. Una visita cuenta una vez aunque tenga entrada y salida pendientes.

## Los trabajos

| Campo | Entrada | Salida |
|---|---|---|
| `id` | `visit-entry-<visitaId>` | `visit-exit-<visitaId>` |
| `type` | `visitEntry` (carril de datos) | `visitExit` (carril de datos) |
| `group` | `visitaId` (la pantalla «Sincronización» las muestra como una sola visita) | ídem |
| `ownerId` | el piletero | el piletero |
| `dependsOn` | nada | el trabajo de su entrada, **si todavía está en el almacén** |
| `payload` | `p_visita_id`, `p_cuenta_id`, `p_timestamp` (UTC, con zona), `p_latitud` y `p_longitud` si hay, `p_registrado_offline` | ídem |

- **Clave de idempotencia**: la que ya tenían las visitas, `(visitaId, tipo)`. El transporte pone `p_tipo` y el servidor responde «ya estaba» si repite. El id del trabajo sale de esa misma clave, así que encolar dos veces lo mismo (doble toque, reintento tras una falla a mitad de camino) deja **un solo trabajo**.
- **D-17**: la entrada lleva el `visitaId` y la hora que registró la pantalla (los mismos del caché local), también sin señal. La salida usa el mismo `visitaId`.
- **D-18**: la salida espera a su entrada. Si la entrada ya salió y se purgó del almacén, la salida no espera a nadie: el servidor responde «ya estaba» o `entrada_pendiente` (clase «reintentar»), nunca una clave foránea que el teléfono tome por definitiva.
- **Hora**: viaja en UTC con zona (D-19 parcial). `p_registrado_offline` es `true` si al encolar el teléfono no tenía red (`ConnectivityPort.check`); si no se puede saber, `false`.

## Qué pasa cuando falla

- **Sin red / 5xx / tiempo agotado / conflicto de serialización**: el trabajo queda pendiente y reintenta con espera creciente (15 s a 5 min), **sin límite de intentos** (D-29). Una salida cuya entrada espera no sale antes.
- **`entrada_pendiente`**: se reintenta.
- **`hotel_no_asignado`, `valor_fuera_de_rango`, `dato_repetido`**: queda `inválido`, visible en «Sincronización» (`SyncView`, #72) con «Reintentar» y «Descartar», **pero todavía no se abre desde ninguna pantalla** (la cablea M-39b / #73). Hasta entonces, una visita rechazada cuenta para el bloqueo de cerrar sesión (`needAttention`) y no hay dónde reintentarla ni descartarla. Hueco aceptado, igual que P3/P4 de la decisión del orquestador del 21/12/2026 (la app no está en producción); **M-39b tiene que estar hecho antes de volver a publicar la app**.
- **Sesión vencida**: el motor se detiene hasta que haya sesión; nada se envía a nombre de otro usuario.
- **El motor no arrancó** (`sl.syncRuntime == null`) o el almacén falla al guardar: la entrada devuelve una falla (`VisitaNotSavedException`) con un aviso que dice qué pasó y qué hacer, y **la visita no queda abierta** en el teléfono (el caché se deshace). Una salida que no se pudo guardar deja la visita abierta para volver a intentar.

## El caché local manda mientras el servidor no confirme

Antes la entrada se intentaba en línea y solo se encolaba si fallaba; ahora siempre se encola y el servidor la ve unos segundos después. Por eso `getVisitaActiva` ya no toma como «caché fantasma» lo que el servidor todavía no vio:

- Si el caché dice que hay una visita y el servidor no la ve (o ve otra), pero **la entrada de esa visita sigue en el motor** sin confirmar, se confía en el caché.
- Si no hay caché y el servidor ve una visita abierta cuya **salida sigue en el motor** sin confirmar, no se muestra otra vez como activa.
- Con la entrada o la salida confirmadas, vale lo que diga el servidor (si un supervisor cerró la visita, el caché se limpia).

## Pruebas

- `test/infra/sync/jobs/visita_job_enqueuer_test.dart`: encolado (ids, hora UTC, dependencia, doble toque), fallas, y de punta a punta con el motor y el transporte reales: entrada y salida sin señal salen en orden y con el mismo identificador, 7 errores de red y 6 conflictos de serialización sin abandonar, `entrada_pendiente`, hotel no asignado, «ya estaba», otro usuario.
- `test/data/repositories/visita_repository_test.dart`: el repositorio encola y no inserta directo; el caché manda mientras no haya confirmación; fallas y reintento.
- `test/infra/sync/jobs/cambio_de_via_visitas_test.dart`: guardas de que el worker no lo registra y de que nadie escribe la cola vieja; conteo y textos de cerrar sesión.
- `test/infra/sync/pending_uploads/storage_pending_uploads_reader_test.dart`: las visitas cuentan y bloquean (una vez por visita).
