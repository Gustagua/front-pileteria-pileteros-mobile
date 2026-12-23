# Sistema de reintentos - GPG Mobile

Cómo decide el motor de sincronización qué hacer cuando un envío no sale bien. Es la regla de ADR-007 (`docs-organizacion`, `docs/decisiones/ADR-007-idempotencia-y-contrato-de-errores-de-sincronizacion.md`) y del contrato de sincronización (`docs/contrato-sync.md`, mismo repo): **todo lo que sube es idempotente y los errores se clasifican por código, en cinco salidas**.

Piezas: `packages/sync_engine/lib/src/engine/` (el motor y `RetryBackoff`) y `lib/infra/sync/adapters/` (los clasificadores, que traducen una respuesta del servidor a un `JobResult`).

---

## 1. Las reglas

1. **Se clasifica por código, nunca por texto.** El código sale del `message` de la RPC (el contrato), del SQLSTATE o del estado HTTP. El texto que ve el piletero sale de una tabla propia de la app (`sync_texts.dart`), no del `message` del servidor.
2. **No hay máximo de intentos.** Un trabajo se espacia, se resalta y se informa, pero **nunca se abandona solo**. La espera no es abandono.
3. **Lo que no sabemos clasificar se reintenta.** Un código que el contrato no lista, una respuesta ilegible o un error inesperado dejan el trabajo `pending` y anotado; no se da por perdido ni por malo.
4. **«Ya estaba» es éxito, pero solo si lo dice el servidor** para la clave del trabajo. Un duplicado de otra restricción (SQLSTATE `23505` que llega hasta el teléfono) es un dato repetido: inválido, nunca éxito.
5. **Lo rechazado queda visible.** Un trabajo `invalid` no se reintenta solo; sale de ahí por una acción del piletero («Reintentar» o «Descartar», en [`pantalla-sincronizacion.md`](./pantalla-sincronizacion.md)).

---

## 2. Las cinco salidas (`JobResult`)

| Resultado | Qué hace el motor |
|---|---|
| `JobDone` (con `alreadyExisted` si el servidor dijo «ya estaba») | El trabajo pasa a `done`, con lo que devolvió el servidor. Los que dependían de él quedan libres |
| `JobRetry` | Vuelve a `pending` con espera creciente (sección 3). Si es `networkDown`, además corta el ciclo |
| `JobInvalid` | Pasa a `invalid`, con su código, visible. Deja esperando solo a sus dependientes (las fotos de un reporte inválido esperan; una foto inválida no frena al reporte ni a las otras) |
| `JobNeedsSession` | Vuelve a `pending` **sin sumar intentos**, corta el ciclo y la cola queda en «necesita iniciar sesión». Un ciclo que sí funciona limpia ese estado; quedarse sin red, no |
| `JobThrottled` | Un 429 frena **toda** la subida hasta su `Retry-After` (tope 60 s; sin encabezado, 5 s). No suma intentos. El motor despierta solo al vencer |

Un error inesperado que lance el transporte devuelve el trabajo a `pending` antes de propagarse: nunca queda en vuelo.

---

## 3. Espera entre intentos (`RetryBackoff`)

Una falla pasajera es **del trabajo**, no de la cola: el trabajo queda `pending` con `nextAttemptAt` guardada en el almacén (sobrevive a reiniciar la app) y el ciclo sigue con el próximo listo. Un reporte trabado no frena al siguiente.

| Intento fallido | Espera |
|---|---|
| 1 | 15 s |
| 2 | 30 s |
| 3 | 1 min |
| 4 | 2 min |
| 5 en adelante | 5 min (tope) |

- Si el servidor pide otra espera, se respeta con el mismo tope.
- **Un solo temporizador** (`retryTimer`) para lo que vence primero; se rearma al terminar cada ciclo, solo mientras la app está abierta.
- **Reloj retrocedido**: al empezar cada ciclo, `JobStore.clampWaits` acorta toda espera guardada que pase de ahora más 5 min. El orden de salida no depende del reloj.
- **«Sincronizar ahora»** (disparo `manual`) manda ya lo que esperaba por una falla pasajera, una sola vez por ciclo. No se saltea la espera de un 429 ni toca lo inválido. Encolar algo nuevo (`jobEnqueued`), en cambio, respeta la espera.

### Falla de red

`JobRetry(networkDown: true)` es la única que **corta el ciclo**: si no hay red, insistir con el resto no sirve. El trabajo no queda con una espera propia: sale con el próximo disparo (red que vuelve, volver a la app). Por si la red no avisa (portal cautivo), el motor deja una prueba armada con la misma espera creciente. La falta de red **nunca cierra la sesión**.

---

## 4. Tablas de clasificación

Las tablas oficiales están en el contrato; el código las repite como funciones puras, probadas fila por fila.

### 4.1 RPC de datos (`rpc_failure_classifier.dart`)

Para reportes, productos y visitas (`SupabaseJobTransport`; todas las llamadas con tiempo máximo de 30 s).

| Qué llega | Clase | Código que se guarda |
|---|---|---|
| Respuesta correcta con el id del servidor; `ya_estaba` si se repitió | Hecho | |
| `message` = `pileta_no_asignada`, `producto_inexistente`, `tarea_inexistente`, `dato_repetido`, `valor_fuera_de_rango`, `hotel_no_asignado`, `cuenta_desactivada` | Inválido | el mismo |
| `message` = `entrada_pendiente` (la salida de una visita cuya entrada no llegó) | Reintentar | el mismo |
| `message` = `sin_sesion`, HTTP 401, `PGRST301`, `PGRST303` | Sin sesión | |
| HTTP 429 | Frenar | |
| `42501` o HTTP 403, **sin** sesión | Sin sesión | |
| `42501` o HTTP 403, **con** sesión | Inválido (casi siempre un despliegue incompleto; se informa) | `permiso_denegado` |
| `23505` (clave duplicada que no es la del trabajo) | Inválido | `dato_repetido` |
| SQLSTATE `40001`, `40P01`, `55P03`, `57014`, o HTTP 5xx | Reintentar | el `message`, o el código |
| Sin respuesta a tiempo | Reintentar y cortar el ciclo | `tiempo_agotado` |
| Sin red (`SocketException`, error de cliente HTTP, handshake) | Reintentar y cortar el ciclo | `sin_red` |
| Cualquier otro código | Reintentar | el que sea |
| Respuesta correcta pero sin el id esperado | Reintentar | `respuesta_invalida` |

`add_product_to_report` conserva su forma (HTTP 200 con `success:false` y el código en `error`): `EXPIRED`, `NOT_OWNER`, `REPORT_NOT_FOUND`, `INVALID_ITEM` y `cuenta_desactivada` son inválido; `NOT_AUTHENTICATED` es sin sesión; `INTERNAL_ERROR` y cualquier otro, reintentar. `idempotent: true` cuenta como «ya estaba».

### 4.2 Fotos (`sign_upload_failure_classifier.dart`)

Para `sign-upload` v3 y el `PUT` (el detalle de los tres pasos está en [`subidor-de-fotos.md`](./subidor-de-fotos.md)).

| Qué llega | Clase |
|---|---|
| `ya_subida` al firmar; `subida` o `vinculada` al confirmar | Hecho (con «ya estaba» en el primer caso, aunque el archivo ya no exista) |
| `sin_sesion` o HTTP 401 | Sin sesión |
| `limite` o HTTP 429 (con `retry_after`) | Frenar |
| `tipo_no_permitido`, `valor_fuera_de_rango`, `dato_repetido`, `foto_descartada`, `cuenta_desactivada` | Inválido |
| `tamano_no_coincide` (la primera vez) | Reintentar: se vuelve a medir el archivo y se declara de nuevo |
| `tamano_no_coincide` si el último error del trabajo ya era ese | Inválido |
| `no_encontrada` (al confirmar) | Reintentar desde «firmar» |
| `almacenamiento_no_disponible`, `error_interno` | Reintentar |
| HTTP 403 sin código, con sesión | Inválido (`sin_permiso`; se informa). Sin sesión: sin sesión |
| Sin respuesta o tiempo agotado | Reintentar y cortar el ciclo |
| `PUT`: 2xx o 412 («ya existe») | Seguir a confirmar |
| `PUT`: 403 | Reintentar con firma nueva (`firma_vencida`) |
| `PUT`: cualquier otro | Reintentar (`subida_http_<estado>`) |
| Cualquier otro código | Reintentar |

El archivo que falta o está vacío es inválido **solo si el servidor pide subirla** (`archivo_no_encontrado`, `archivo_vacio`); el piletero la saca de nuevo o la descarta con constancia. **Una falla de una foto nunca la omite en silencio**, y el reporte nunca se da por completo sin ella.

---

## 5. Idempotencia: qué hace seguro repetir

El teléfono genera una clave por trabajo y repetir un envío no duplica nada:

| Trabajo | Clave | Quién la resuelve |
|---|---|---|
| Reporte | `p_client_local_id` = id del trabajo (la clave local del borrador), por piletero | `submit_reporte_v2` devuelve el mismo reporte; las fotos declaradas que no conocía se suman |
| Foto | `foto_id` = UUID v5 de `<reporte>/<ruta relativa>` | `sign-upload` arma la misma clave de objeto; `ya_subida` si ya estaba |
| Producto | `p_client_local_id` = UUID v7 del trabajo | `add_product_to_report` responde `idempotent: true` |
| Visita | `(visita_id, tipo)` con ids `visit-entry-<visitaId>` y `visit-exit-<visitaId>` | `registrar_ingreso` responde «ya estaba» |

Por eso un doble toque, una respuesta perdida (el servidor aplicó y el teléfono no se enteró), un cierre de la app a mitad de un envío o un reintento de la reconciliación no producen duplicados: el trabajo vuelve a salir y el servidor dice «ya estaba». Lo que quedó en vuelo al morir la app vuelve a `pending` al arrancar.

El «conflicto» de la base (SQLSTATE de serialización o interbloqueo) es pasajero: se reintenta. Ya no existe el concepto de «409 Conflict» como reintento especial del reporte.

---

## 6. Dónde se ve y cómo se prueba

- **Para el piletero**: la pantalla «Sincronización» y el indicador de Home muestran el motivo por código y, si el servidor pidió esperar, «Próximo intento en N s». «Cola de Envío» en Configuración abre esa pantalla.
- **Para soporte**: el exportador arma un ZIP con el trabajo, su estado, intentos y código de error (nunca claves ni sesión).
- **Tests**: `packages/sync_engine/test/engine/` (`reintento_por_trabajo_test`, `retry_backoff_test`, `espera_del_429_test`, `sesion_test`, `cola_de_error_test`, `reloj_test`, y `caos_test`, que corre 120 semillas de operaciones al azar incluidos cortes de red, rechazos, 429, 401 y matar la app a mitad de un envío) y `test/infra/sync/adapters/` (los clasificadores, fila por fila).
