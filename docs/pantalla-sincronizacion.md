# Pantalla «Sincronización» e indicador global

Implementa M-39a (SYNC-32, `sync-mobile.md` §5.10). La pantalla y el indicador se programaron **contra el contrato de avisos del motor** (`SyncProgressPort` y `JobStore` de `packages/sync_engine`), con un motor falso en los tests. **No están cableados todavía**: los conecta M-39b (motor real, listas de reportes, entrada desde Home y Configuración).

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

## Lo que M-39b tiene que implementar en `SyncActions`

- `retry`: `JobStore.requeue(id)` y despertar al motor.
- `discard`: descartar con **constancia** (P-10, `contrato-sync.md` §4): para una foto, `sign-upload` con `accion: "descartar"` y después `JobStore.discard(id)`; el reporte queda mostrando «1 foto no se pudo enviar». Los trabajos que dependen (las fotos y productos de un reporte descartado) los borra el almacén. La pantalla avisa de ellos antes, con el mismo cálculo.
- `export`: el exportador (`FailedReportExporter`) del reporte o la visita del trabajo, y compartir el archivo.
- `retakePhoto`: la cámara y el reemplazo de la foto en el reporte ya encolado (pendiente de decisión, ver `pendientes`).
- `syncNow`: `SyncEngine.syncNow()`. Ese disparo **manual** manda ya lo que espera su próximo intento por una falla pasajera (sin red, 5xx, tiempo agotado; una sola vez por ciclo). No se saltea la espera de un 429 ni toca lo inválido. Decisión del orquestador (21/12/2026) en el issue #28, hecha en #94.

## Cuando el servidor pidió esperar (429)

La espera de un 429 frena toda la subida, también al botón. El aviso del motor trae `SyncProgress.waitingUntil` (la hora hasta la que espera) y el indicador suma debajo una segunda línea chica, «Próximo intento en N s», con la cuenta bajando cada segundo mientras está a la vista (`SyncIndicatorBar`). Es **sea cual sea el texto principal** (también con «Necesita atención» por un reporte inválido): ni el texto principal ni la prioridad del indicador cambian. Al llegar a cero la línea desaparece hasta el próximo aviso. Así «Sincronizar ahora» nunca parece muerto: o manda lo que esperaba, o dice cuánto falta.

## Casos que cubre (y prueban `test/presentation/features/sync/`)

Sin pendientes, cargando, error de lectura (con «Reintentar»; si ya había lista, se sigue mostrando con un aviso), subiendo, inválido, sin red y sin sesión. Una acción en curso sobre un trabajo ignora el segundo toque, las acciones se hacen de a una y en orden, y una falla vuelve a habilitar los botones sin mostrar el error crudo. Volver atrás y reentrar con el mismo controlador o con uno nuevo muestra lo mismo. Listas largas (se arman de a poco), textos largos y texto al 200 %.

Fuera de esta pantalla: la preferencia «Subir fotos solo con Wi-Fi» (SYNC-33) y los trabajos de otro usuario apartados (§5.9).
