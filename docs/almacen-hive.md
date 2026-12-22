# Almacén de trabajos sobre Hive (`HiveJobStore`)

SYNC-21 (mobile#30). Es la cola persistente del motor nuevo (`packages/sync_engine`): implementa `JobStore` en `lib/infra/sync/store/hive_job_store.dart` y pasa la misma suite de contrato (`runJobStoreContract`) que el almacén en memoria, también después de cerrar y reabrir el box. Está cableado a la app en el arranque (mobile#65, `docs/cableado-del-motor.md`) y es la única cola: lleva reportes, fotos, productos y visitas.

## Qué guarda

- Un box nuevo, `HiveBoxes.syncJobs` (`sync_jobs_box`), de texto. Cada trabajo es su JSON (`SyncJob.toJson`) bajo su id. Sin adaptadores de Hive: el formato es el del paquete.
- Una entrada de metadatos, `__meta__`, con la última secuencia entregada. Va en el mismo box y en la misma escritura que el trabajo que la subió, así que una no existe sin la otra. La secuencia nunca retrocede: si los metadatos faltan o no se leen, vale la más alta que se vea en los trabajos.
- Hoy se abre **sin cifrar**, como todos los boxes de datos de la app ([`offline-storage.md`](offline-storage.md) §3). `HiveJobStore.open` acepta un `encryptionCipher` opcional para el día que se decida cifrar; hoy nadie lo pasa.
- Las claves de Hive son texto ASCII de hasta 255 caracteres: un id que no lo cumple (o `__meta__`) se rechaza con `SyncStoreError(invalidJob)`. Un UUID cumple.

## Atomicidad

Cada operación hace **una sola escritura** al box (`putAll` o `deleteAll`) y recién si salió bien cambia el estado en memoria. Un lote (`enqueueAll`) entra entero o no entra. Las operaciones corren de a una, en orden de llamada: dos llamadas sin esperar no se entrelazan (dos `claimReady` seguidos no toman el mismo trabajo). Un solo isolate: el worker de fondo no abre este box.

## Un box dañado nunca se borra (D-20, T-22)

`HiveJobStore.open` abre con `openBoxPreservingCorrupt`:

- Si el box no abre, el archivo original se renombra al lado (`sync_jobs_box.hive.corrupto-<fecha>`, y su `.hivec`), se rescata lo legible desde una copia y el almacén arranca con eso (o vacío). El original apartado no se toca.
- El resultado (`HiveJobStoreOpening`) trae `quarantinedPath`, `recoveredCount` y `unreadableKeys`; `needsNotice` dice si hay algo que avisar. También sale un `warn` por `LoggerPort` (`box_quarantined`, `job_store_unreadable`).
- Una entrada que el box abrió pero no se puede leer (JSON roto, o un tipo de una versión más nueva) tampoco se borra: queda en el box, el almacén la saltea, la informa en `unreadableKeys` y no deja que un trabajo nuevo pise su id.

El aviso al piletero («No pudimos leer lo pendiente de envío») y la reconciliación con los borradores (reencolar lo que falte) están hechos en #42: ver `docs/cambio-de-via-reportes.md`.

Aviso por si se cifra (decisión que hoy no está tomada): con un box cifrado, una clave equivocada hace fallar la apertura igual que un archivo dañado y dispararía la cuarentena. Habría que abrir el box solo con la clave ya validada (LUS, `LusKeyService`).

## Esperas y reloj retrocedido (`clampWaits`)

`JobStore.clampWaits({now, atMost})` acorta toda espera guardada (`nextAttemptAt` de un `pending`) que pase de `now + atMost`. El motor lo llama al empezar cada ciclo con `atMost = retryBackoff.max` (5 min). Solo toca la espera: no cambia estado, intentos ni error. Decisión del orquestador (21/12/2026) en el issue #30.

## «Sincronizar ahora» y las esperas (`claimReady(ignoreWaits:)`)

`claimReady` acepta `ignoreWaits: true`: la espera guardada (`nextAttemptAt`) no cuenta, pero el dueño, las dependencias y el estado siguen valiendo (un inválido no se toma) y la espera no se borra. `exceptIds` deja afuera ids puntuales. El motor los usa solo en un ciclo manual: toma lo que espera por una falla pasajera y deja afuera lo que ya falló en ese mismo ciclo, para no insistir (issue #94). Todo doble de `JobStore` tiene que reenviar los dos parámetros.
