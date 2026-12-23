# Limpieza de fotos del teléfono (`PhotoFileSweeper`)

M-32c (SYNC-23, mobile#68; `sync-mobile.md` §5.6 y §5.8; contrato: `docs/contrato-sync.md` §4 de `docs-organizacion`). Decisión P-07 de Cristian (18/12/2026): «72 h al principio». **Cableado en #42** (`docs/cambio-de-via-reportes.md`): lo llama `ReportHousekeepingTask` después de cada ciclo que subió bien, con el usuario de la sesión.

El trabajo de subida (`PhotoUploadTransport`) **nunca borra el archivo**. Las fotos del teléfono se borran solo en la limpieza (`lib/infra/sync/photo_cleanup/`): este barrido y el de las fotos trabadas (abajo). Los dos son conservadores: ante la duda no borran.

## Cuándo se borra un archivo

Las cuatro condiciones, juntas:

1. El trabajo de la foto está `done` y su `result.estado` es `vinculada` (ver abajo los casos de «Sacar de nuevo»): el servidor informó, al confirmar, que la foto quedó unida a su reporte. `subida` (todavía sin reporte), `ya_subida` o un resultado sin estado **no alcanzan**: el archivo se queda.
2. Pasaron **más de 72 horas** (`kPhotoGracePeriod`) desde `finishedAt`, que es la hora en que el motor registró esa respuesta. «Más de» es estricto: a las 72 h justas todavía no. Con el reloj del teléfono atrasado (hoy antes de `finishedAt`) tampoco. El plazo se pasa por parámetro (`gracePeriod`): P-07 prevé bajarlo a cero después de las primeras versiones.
3. Nada que lo retenga nombra el archivo (T-25), ver abajo.
4. Se pudo leer todo y nadie frenó el barrido, ver abajo.

### «Sacar de nuevo» (#147)

- La foto **reemplazada** (las de `reemplaza` en el trabajo de la nueva) sale cuando el trabajo nuevo está `done`, sea cual sea su estado: el servidor ya confirmó el reemplazo, así que no espera las 72 h. Mientras no está `done`, el `payload` del trabajo nuevo la nombra y se queda. El borrador ya nombra la foto nueva desde que se sacó.
- Si la original ya había llegado (`result.estado` = `original_ya_llegada`), la nueva no se envió y sale con las mismas condiciones que una vinculada (72 h y sin nadie que la nombre); la original, también a las 72 h, cuando ya no la nombre el borrador.

Es del **usuario de la sesión**: `sweep(ownerId:)` solo borra fotos de ese dueño. Los trabajos de otro usuario no se tocan (pero sí protegen sus archivos).

## Qué cuenta como «nombrar» un archivo (T-25)

Se compara por **texto contenido**: la ruta relativa de la foto (`report_photos/<archivo>`) tiene que aparecer dentro de algún texto de los de abajo. Así una ruta absoluta de otro contenedor de iOS (los borradores las guardan absolutas, D-27) sigue protegiendo. Contener es más amplio que igualar: lo único que puede pasar es dejar un archivo de más.

| Quién | De dónde sale |
|---|---|
| Trabajos del motor | El `payload` de **todos** los trabajos del almacén (de cualquier tipo y usuario, en cualquier estado) salvo las fotos que el mismo barrido está por borrar. Una foto vinculada dentro del plazo que apunta al mismo archivo lo protege. |
| Borradores sin enviar | `ReportDraftModel.fotosPaths`, de todos los que no están `complete` (`BoxPhotoReferences.unsentDrafts`). |
| Borradores enviados (`complete`) | Retienen **solo los archivos que el servidor no confirmó** (`BoxPhotoReferences.sentDrafts`, `sentReferences`). |

### El borrador enviado no retiene una foto confirmada (#152)

El borrador de un reporte enviado dura más de 7 días y sigue nombrando sus fotos. Si retuviera las confirmadas, el trabajo se purgaría antes que el archivo y nadie volvería a saber que la foto había llegado: quedaba para siempre en el teléfono. Por eso una foto **confirmada** (la del trabajo `vinculada`, o la original que ya había llegado: `result.original`) se borra a las 72 h aunque su borrador enviado exista. El borrador no se toca; la foto de ese reporte se ve desde el servidor (`ReportPhotoLoader`: teléfono → caché → `sign-read`). Sin conexión se ve solo si ya se había abierto (queda en la caché).

Las colas viejas (reportes y genérica) **ya no se miran**: se retiraron en SYNC-40 ([`sin-cola-vieja.md`](sin-cola-vieja.md)) y sus boxes no se abren. Un archivo que solo esas colas nombraban deja de estar protegido; no hay teléfonos con esas colas en uso (decisión «Usuarios hoy», 18/12/2026).

## El trabajo no se purga antes que el archivo

La tarea del ciclo purga los trabajos hechos a los 7 días, salvo los que `jobsHoldingFiles()` devuelve: los de cualquier usuario que todavía tengan en el teléfono un archivo que el barrido va a borrar (el propio, si quedó `vinculada` o la original ya había llegado; y los que reemplazó). Cubre el barrido frenado, un archivo que no se pudo borrar y las fotos de otro usuario, que se barren cuando él inicia sesión. Si esa consulta falla, no se purga nada.

## Fotos trabadas (`StuckPhotoSweeper`, #152)

Archivos de `report_photos/` sin un resultado que mirar:

- **Sin ningún trabajo** y sacadas hace más de 7 días (`kOrphanPhotoAge`): las que quedaron trabadas antes de #152.
- **Trabajo hecho sin vínculo informado** (`subida`, `ya_subida`) hace más de 72 h.

Nunca mira lo que nombre un trabajo sin terminar o un borrador sin enviar. Se le pregunta al servidor con `sign-upload` `confirmar`, que verifica el objeto y no anota nada de una foto que no conoce, y **solo se borra si contesta `vinculada`**. `subida`, `no_encontrada`, `foto_descartada` o `tamano_no_coincide` dejan el archivo (y no se vuelve a preguntar hasta que la app se reinicie); sin red, sin sesión o con cualquier otro error se corta y sigue en la próxima corrida. Como mucho 20 preguntas por corrida (`kStuckChecksPerRun`).

El `foto_id` sale del trabajo o, sin trabajo, del id del reporte y la ruta (`photoJobId`). El reporte es: el borrador enviado que nombra el archivo; o el prefijo del nombre (fotos sacadas de nuevo); o, para las del formulario (`draft_<pileta>_<microsegundos>_<n>`), los reportes de esa pileta que este usuario envió (marcas `report_enqueued_<id>`) a menos de 48 h de la foto. Si ninguno es, el servidor contesta `no_encontrada` y el archivo se queda.

## Cuándo el barrido no corre (y no borra nada)

`PhotoSweepReport.blockedReason` dice por qué:

- **Una fuente no se pudo leer** (`PhotoReferenceUnavailable`): box cerrado o nulo, entrada de un tipo desconocido, cualquier error de lectura. Sin saber qué se nombra no se sabe qué es seguro borrar.
- **El almacén de trabajos no se pudo leer.**
- **Una compuerta (`PhotoSweepGate`) devolvió un motivo o falló.** Es lo que usa quien cablea para decir «la migración de las colas viejas no terminó» (#42, T-25). `hiveJobStoreSweepGate(opening)` cierra el barrido si el box de trabajos se abrió dañado o con entradas ilegibles (lo que no se pudo leer podría nombrar archivos).
- **Ya hay un barrido en curso:** la segunda llamada no hace nada.

Un archivo que no se puede borrar (permisos, disco) no frena a los demás: se cuenta en `failed` y se reintenta en el próximo barrido. Un archivo que ya no está cuenta como `alreadyGone`, no como error: el barrido es idempotente.

## Al cablear (#65, #42)

- Usar `PhotoFileSweeper.forDrafts` (borradores enviados y sin enviar) con `gates:` = `hiveJobStoreSweepGate`. Los boxes se pasan como función (`() => box`) para leerlos recién al barrer.
- Llamarlo después de un ciclo con éxito y al abrir la app, con el usuario de la sesión.
- **`SyncEngine.purge(retention)` tiene que usar un plazo mayor a 72 h** (hoy 7 días) y la purga del ciclo pasa `keep: jobsHoldingFiles()`: el barrido necesita el trabajo `done` para saber qué archivo es.
- Un trabajo hecho que nunca llegó a `vinculada` (`subida`, `ya_subida`) lo resuelve el barrido de trabadas. Lo que el servidor no tiene (fotos quitadas del formulario, por ejemplo) queda en el teléfono: el borrado de **archivos huérfanos** sin confirmación (`sync-mobile.md` §5.8) no está implementado.
