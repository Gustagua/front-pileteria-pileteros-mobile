# Pantalla «Sincronización» e indicador global

Implementa M-39a (SYNC-32, `sync-mobile.md` §5.10) y su conexión al motor real, M-39b (mobile#73). La pantalla y el indicador se programaron **contra el contrato de avisos del motor** (`SyncProgressPort` y `JobStore` de `packages/sync_engine`), con un motor falso en los tests; M-39b los conecta con el motor real (acciones, listas de piletas y de reportes, entrada desde Home, Configuración y el aviso de cierre de sesión). Ver «Cableado (M-39b)» más abajo.

Código: `lib/presentation/features/sync/`.

## Piezas

| Archivo | Qué hace |
|---|---|
| `sync_texts.dart` | Todos los textos (§5.10) y la tabla de motivos por **código** de error. El `message` de un `JobError` nunca se muestra: un código que no está en la tabla da el motivo genérico y el código acompaña al mensaje «para soporte». |
| `sync_overview.dart` | Calcula, con trabajos armados a mano, qué se muestra: grupos (reporte, visita, producto), su estado («En el teléfono», «Enviando», «Enviado, faltan 2 fotos», «Necesita atención») y el texto del indicador. Sin Flutter. |
| `sync_actions.dart` | `SyncActions`: lo que la pantalla le pide al motor (`syncNow`, `retry`, `discard`, `export`, `retakePhoto`). Lo implementa M-39b. |
| `viewmodels/sync_status_controller.dart` | Une avisos + cola + acciones. Un controlador sirve a la pantalla y al indicador. |
| `views/sync_view.dart` | La pantalla. |
| `widgets/sync_indicator.dart` | `SyncIndicator` (con controlador) y `SyncIndicatorBar` (con un estado). |

## Qué lee

- **Avisos**: `SyncProgressPort.updates` (broadcast; al suscribirse entrega el último aviso). De ahí salen la fase (sin red, sin sesión, esperando), los bytes por subir, la transferencia en curso y la última sincronización completa.
- **Cola**: `JobStore.list(ownerId:)`, que se vuelve a leer con cada aviso y después de cada acción. Los trabajos se agrupan por `group` (el reporte con sus fotos y productos, la visita con su entrada y su salida).
- El aviso no distingue reportes de fotos (cuenta trabajos): el texto «2 reportes esperan» sale de los grupos de la cola.

## Cableado (M-39b, mobile#73)

Las acciones las implementa `EngineSyncActions` (`lib/infra/sync/runtime/engine_sync_actions.dart`) sobre el motor y el almacén reales:

- `syncNow`: `SyncEngine.syncNow()`. Ese disparo **manual** manda ya lo que espera su próximo intento por una falla pasajera (sin red, 5xx, tiempo agotado; una sola vez por ciclo). No se saltea la espera de un 429 ni toca lo inválido. Decisión del orquestador (21/12/2026) en el issue #28, hecha en #94.
- `retry`: `SyncEngine.requeue(id)` y pide un ciclo **sin esperarlo** (una subida puede durar minutos: el botón vuelve a habilitarse en seguida; el resultado lo ve el piletero en la lista).
- `discard`: **con constancia** (P-10, `contrato-sync.md` §4) para una foto: primero `sign-upload` con `accion: "descartar"` y después `SyncEngine.discard`. Si el servidor no se entera (sin red) la foto **se queda en la cola** y se avisa. Los trabajos que dependen (las fotos y productos de un reporte descartado) los borra el almacén; la pantalla avisa de ellos antes, con el mismo cálculo. Un producto o una visita no necesitan constancia.
- `export`: `SyncJobExporter` (`lib/data/services/sync_job_exporter.dart`). Un trabajo de un reporte sale por el exportador de reportes (datos, fotos y log); una visita o un producto suelto salen en un ZIP con los trabajos de su grupo (tipo, estado, intentos, código del error y datos que viajan; nunca claves ni sesión). Después abre la hoja de compartir.
- `retakePhoto` («Sacar de nuevo», decisión del orquestador del 20/12/2026, P3, y de Cristian del 22/12/2026, «El servidor reemplaza», #147): abre la cámara desde la misma pantalla; la foto nueva es **otro trabajo de foto del mismo reporte** (id derivado de su archivo, `dependsOn` el reporte si sigue en la cola) y **reemplaza a la vieja**, que sale de la cola **sin constancia** (la foto sí se sacó). Primero entra la nueva y después sale la vieja: la foto que el piletero acaba de sacar nunca se pierde. El trabajo nuevo anota a quién reemplaza (`reemplaza` en el `payload`) y el subidor se lo avisa al servidor (ver `subidor-de-fotos.md`, «Reemplazar una foto»); el borrador del reporte pasa a nombrar la foto nueva. Si la app se cortó entre guardar la nueva y sacar la vieja, el siguiente «Sacar de nuevo» solo termina lo que faltaba, sin abrir la cámara. «1 foto no se pudo enviar» queda solo para el descarte sin reemplazo. «Descartar» una foto que reemplaza a otra hace primero el reemplazo, así queda una sola constancia (sobre la nueva) y el reporte no espera la vieja para siempre. Si en ese momento la original ya había llegado, en vez de «Se descartó Foto N de M.» dice «Se descartó la foto nueva. La original ya había llegado y sigue en el reporte.»
- **Una foto que el servidor ya descartó** (`foto_descartada`, por ejemplo tras un «Descartar» cuya respuesta se perdió; decisión del orquestador del 23/12/2026, #147): el motivo es «El reporte ya quedó sin esta foto, porque antes se descartó. Si hace falta, avisá a tu supervisor.» No ofrece «Reintentar» ni «Sacar de nuevo», y «Descartar» la saca de la cola **sin volver a avisarle al servidor**, así queda una sola constancia.

### Quién la abre

- **Home**: el indicador global (`SyncIndicatorSlot`) debajo de la bienvenida. Al tocarlo abre la pantalla. Aparece apenas hay sesión y motor arrancado.
- **Configuración → «Cola de Envío»**: el mismo indicador, arriba de los contadores, abre la pantalla (con «Reintentar» y «Descartar» también para productos y visitas).
- **Aviso de cierre de sesión**: cuando algo sin enviar bloquea el cierre suma «Ver lo pendiente», que abre la pantalla. El texto de los rechazados dice «abrí «Sincronización» y tocá «Reintentar»».
- **Lista de reportes**: toca un reporte que solo está en el teléfono y abre la pantalla.
- **Detalle de un reporte**: si alguna foto se ve desde el teléfono porque todavía no se envió, debajo de la galería va «N fotos todavía no se enviaron» con «Ver envío» (`UnsentPhotosNotice`, mobile#140); con el envío rechazado dice además «Necesita atención». Sigue a la cola: se va cuando la foto queda hecha y, si sale de la cola (descartada o sacada de nuevo), el detalle vuelve a pedir las fotos del reporte.

### Un controlador por usuario

`SyncStatusHub` (`sync_status_hub.dart`) arma **un** `SyncStatusController` por usuario de la sesión, lo escucha al motor y lo comparten el indicador de Home, las listas y la pantalla (`sl.syncStatus`). Si cambia el usuario, cierra el anterior. `openSyncScreen(context)` (`open_sync_screen.dart`) la abre; si todavía no hay estado (sin sesión o motor sin arrancar) lo dice con un aviso. El nombre del reporte sale de la pileta (`Reporte de Pileta Norte, 20/12, 14:35`) cuando el catálogo la conoce.

## Estado real en las listas (D-26)

- **Reportes** (`ReportsListViewModel`, `reports_list_view.dart`): los reportes que solo están en el teléfono aparecen **arriba** de los del servidor, armados desde su comando (`reporteFromQueuedJob`), sin número, con su estado real: «En el teléfono», «Enviando», «Enviado, faltan 2 fotos», «Necesita atención». Un reporte que ya llegó al servidor pero tiene fotos por enviar (o algo que necesita atención) lleva el mismo estado: se cruzan por `client_local_id` (el id del trabajo del reporte). Cuando un reporte termina de llegar, se vuelve a leer la primera página (sin vaciar la lista) y aparece con su número. Con **filtros activos** solo se ven los del servidor (un filtro lo resuelve el servidor). **Sin conexión** (o con un error), los pendientes se ven igual y el aviso va debajo.
- **Piletas** (`PoolsListViewModel`): la pileta con un reporte de hoy en la cola muestra su estado real debajo del nombre (`ReportSyncStatusRow`). Con el reporte completado y su envío en «Necesita atención», la tarjeta no dice «Reporte completado» ni lleva la insignia verde (mobile#118).
- **Hoteles** (`HotelsListViewModel`, `HotelCard`): con todas las piletas cargadas y alguna con el envío en «Necesita atención» (`poolsNeedingAttentionToday`, mobile#125), la tarjeta no muestra el tilde verde de «todo completado»: va el mismo estado, con su ícono y color de error. El contador «N/M» y el cierre de la visita (`completedCount`, `allCompleted`) no cambian.
- **Al enviar un reporte**: «Reporte guardado. Se está enviando.» en lugar de «¡Reporte enviado!».

## Cuando el servidor pidió esperar (429)

La espera de un 429 frena toda la subida, también al botón. El aviso del motor trae `SyncProgress.waitingUntil` (la hora hasta la que espera) y el indicador suma debajo una segunda línea chica, «Próximo intento en N s», con la cuenta bajando cada segundo mientras está a la vista (`SyncIndicatorBar`). Es **sea cual sea el texto principal** (también con «Necesita atención» por un reporte inválido): ni el texto principal ni la prioridad del indicador cambian. Al llegar a cero la línea desaparece hasta el próximo aviso. Así «Sincronizar ahora» nunca parece muerto: o manda lo que esperaba, o dice cuánto falta.

## Casos que cubre (y prueban `test/presentation/features/sync/`)

Sin pendientes, cargando, error de lectura (con «Reintentar»; si ya había lista, se sigue mostrando con un aviso), subiendo, inválido, sin red y sin sesión. Una acción en curso sobre un trabajo ignora el segundo toque, las acciones se hacen de a una y en orden, y una falla vuelve a habilitar los botones sin mostrar el error crudo. Volver atrás y reentrar con el mismo controlador o con uno nuevo muestra lo mismo. Listas largas (se arman de a poco), textos largos y texto al 200 %.

Fuera de esta pantalla: la preferencia «Subir fotos solo con Wi-Fi» (SYNC-33, está en Configuración; la pantalla solo avisa cuántos MB esperan el Wi-Fi: ver `fotos-solo-wifi.md`) y los trabajos de otro usuario apartados (§5.9).
