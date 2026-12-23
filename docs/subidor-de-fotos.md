# Subidor de fotos del motor nuevo

Implementa M-32b (SYNC-23, `sync-mobile.md` §5.6 y §5.8). Es el `JobTransport` del carril de fotos del paquete `packages/sync_engine`: firma con `sign-upload` v3, hace el `PUT` leyendo el archivo por partes y confirma. El motor lo usa desde el cableado (#65, `docs/cableado-del-motor.md`: `RoutingJobTransport` manda `photo` acá), y las fotos se encolan desde el cambio de vía de reportes y fotos (#42, `docs/cambio-de-via-reportes.md`). Contrato: `docs/contrato-sync.md` §4 de `docs-organizacion` y `docs/sign-upload-v3.md` de `backend-supabase`.

Reemplaza a `SignedUploadImageRepository` y a `image_uploader.dart` (las borra #44, no este issue).

## Piezas (`lib/infra/sync/adapters/`)

| Archivo | Qué hace |
|---|---|
| `photo_upload_transport.dart` | `PhotoUploadTransport`: el `JobTransport` de los trabajos `photo`. Los tres pasos y el aviso de progreso. |
| `sign_upload_client.dart` | `SignUploadApi` (puerto) y `SupabaseSignUploadApi` (Edge Function `sign-upload`, acciones `subir`, `confirmar`, `descartar` y `reemplazar`). Las fallas llegan como `SignUploadException(status, code, retryAfter)`. |
| `object_put_client.dart` | `ObjectPutClient` (puerto) y `HttpObjectPutClient` (`dart:io`): `PUT` en streaming, con corte si no avanza ningún byte en 30 s. |
| `sign_upload_failure_classifier.dart` | La tabla de clasificación del contrato como funciones puras. |
| `photo_replacement.dart` | `replaceOnServer`: el pedido «reemplazar» de «Sacar de nuevo» (#147). |
| `photo_job_payload.dart` | `PhotoJobPayload` (lo que lleva el `payload` del trabajo) y `PhotoPaths` (ruta absoluta ↔ relativa). |

## El trabajo

`payload` (JSON, los nombres no cambian): `fotoId` (UUID, el `foto_id` de `sign-upload`), `reporteLocalId` (el `client_local_id` del reporte), `ruta` (**relativa** a la carpeta de documentos, con `/`), `bytes` (tamaño al capturar), `tipo` (MIME) y, opcional, `capturadaEn` (UTC; cuándo se sacó, leída del nombre del archivo; solo para medir cuánto tarda en subir, ver `observabilidad.md` §9: el subidor no la usa). Quien encola arma el trabajo con `PhotoJobPayload.forCapturedFile(...)` y la ruta con `PhotoPaths.toRelative(rutaAbsoluta)`. `group` = reporte al que pertenece (para la pantalla).

**Dos convenciones de payload** (decisión del orquestador, 20/12/2026, por el mapa de decisiones): el payload de un trabajo de **datos** (reporte, producto, visita; `SupabaseJobTransport`, #63) lleva los parámetros de la RPC con sus mismos nombres (`p_*`) y viaja tal cual. El payload de una **foto** es estado del teléfono (`fotoId`, `reporteLocalId`, `ruta`, `bytes`, `tipo`) que el subidor traduce al pedido de `sign-upload`; por eso no copia sus nombres. Un estado del `PUT` que el contrato no lista se reintenta con el código `subida_http_<estado>` (misma regla que #63). «Se repite» `tamano_no_coincide` significa que el último error del trabajo ya era ese; no hay contador nuevo.

## Reemplazar una foto (#147)

Un trabajo de foto puede llevar `reemplaza`: la lista, de la más vieja a la más nueva, de las fotos cuyo lugar toma (`fotoId` y `ruta`). Antes de firmar, el subidor pide `accion: "reemplazar"` por cada par consecutivo (vieja → siguiente → esta); repetirlo da lo mismo, así que un corte en el medio se resuelve con el reintento del trabajo.

- `reemplazada`: sigue con los tres pasos.
- `vinculada` (la vieja ya había llegado según el registro, que no mira el archivo; decisión del orquestador del 23/12/2026): pide `subir` de la vieja con el tamaño y el tipo de la nueva.
  - `ya_subida`: la original está. El trabajo queda hecho con `result.estado` = `original_ya_llegada`, la nueva **no se sube**, el borrador vuelve a nombrar la original y la app avisa «La foto original ya había llegado, así que la nueva no se envió.» (marca en el box de ajustes; Home lo muestra al momento o al abrir).
  - `subir` (`motivo: "faltante"`): el archivo se perdió en el servidor. Se repite «reemplazar» y se sube la nueva. Si aun así no contesta `reemplazada`, se reintenta (`reemplazo_sin_resolver`).

## Los tres pasos

1. **Firmar** (`accion: "subir"`). Con los datos del trabajo, sin necesidad del archivo. Si el archivo está, se declara su tamaño de hoy (si cambió desde la captura); si no, el de la captura.
   - `ya_subida` → el trabajo queda **hecho con «ya estaba»**, aunque el archivo ya no exista (T-26).
   - `subir` (también con `motivo: "faltante"`) → paso 2. Solo acá, si el archivo falta o está vacío, el trabajo es **inválido** (`archivo_no_encontrado`, `archivo_vacio`).
   - Excepción: sin archivo **y** con 0 bytes de captura (un envío perdido que se volvió a armar desde el borrador) no se puede pedir la firma: se pregunta con `confirmar`. `vinculada` o `subida` = hecho; `no_encontrada` = `archivo_no_encontrado` (#152).
2. **Subir.** Un `PUT` a la dirección firmada con los encabezados tal cual (menos `Host` y `Content-Length`, que arma `dart:io`). El archivo se lee con `File.openRead()` (partes de 64 KiB, a medida que el socket las acepta): memoria constante. Si el archivo no pesa lo medido, `archivo_cambio` (reintentar, vuelve a medir).
3. **Confirmar** (`accion: "confirmar"`). El servidor verifica el objeto. **Acá el trabajo queda hecho**, con `result.estado` = `subida` o `vinculada` (el que necesita la limpieza de #68).

**El trabajo nunca borra el archivo.**

## Clasificación

Por código, nunca por texto (D-04). En el `PUT`: 2xx y 412 → confirmar; 403 → `firma_vencida` (reintentar, firma nueva); cualquier otro → reintentar (`subida_http_<estado>`). En `sign-upload`: `sin_sesion`/401 → sin sesión; `limite`/429 → frenar con `retry_after`; `tipo_no_permitido`, `valor_fuera_de_rango`, `dato_repetido`, `foto_descartada`, `sin_acceso` → inválido; `tamano_no_coincide` → reintentar **una vez** (si el último error del trabajo ya era ese, inválido); `no_encontrada`, `almacenamiento_no_disponible`, `error_interno` → reintentar; 403 con sesión → inválido e informado (`onPermissionDenied`); sin respuesta o tiempo agotado → reintentar y cortar el ciclo. Un código que el contrato no lista se reintenta: lo que no sabemos clasificar no se da por perdido.

## Tiempos y progreso

- Firmar y confirmar: 30 s cada uno. `PUT`: 30 s sin avanzar un byte (conexión, envío o espera de la respuesta).
- Progreso: `send(onProgress: (enviados, total))` en cada parte, y, si se da `progress`, `SyncProgressPort` con `active` (`ActiveTransfer`) al avanzar cada 1 %, sin pisar lo que el motor dijo de la cola; al terminar, `active` vuelve a `null`. Los bytes «enviados» son los entregados al socket: con contrapresión, dentro de unos cientos de KB de lo que salió de verdad.

## Qué falta (otros issues)

- Hecho en #65: el transporte está cableado al motor (`RoutingJobTransport`) y el motor ya pasa `onProgress` a `send` (#29). Hecho en #42: `ReportJobEnqueuer` encola cada foto junto con su reporte.
- Hecho en #72 y #73: la acción «descartar» (`accion: "descartar"`) y su pantalla.
- Borrar el archivo local (vinculada + 72 h): hecho en #68, `PhotoFileSweeper`; ver `docs/limpieza-de-fotos.md`. Cableado en #42, como tarea del ciclo (`ReportHousekeepingTask`).
- Preferencia «Subir fotos solo con Wi-Fi»: la decide quien elige qué trabajos reclama el motor, no el transporte (#40).
