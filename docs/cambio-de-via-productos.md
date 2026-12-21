# Cambio de vía de los productos agregados (SYNC-25)

Mobile#33. Cubre D-29 (se abandonaban tras 5 errores) y deja D-21 en manos del servidor (`add_product_to_report` idempotente, backend#37). Decisión de Cristian (18/12/2026, «Usuarios hoy»): no hay nadie usando la app, así que **no se migran los ítems de la cola vieja** ni se mantiene compatibilidad.

## Qué cambió

- Agregar un producto a un reporte ya enviado (`ReportRepositoryImpl.addProductToReport`) encola un trabajo `product` en el motor nuevo, por `ProductJobEnqueuer` (`lib/infra/sync/jobs/product_job_enqueuer.dart`) y el almacén que despierta al motor (`sl.syncRuntime.jobStore`).
- El worker de fondo **ya no registra** `AddProductProcessor` (`background_sync_service.dart`), en la misma versión: un producto no puede salir por las dos vías.
- La cola vieja (`add_product_queue_box`) **deja de escribirse**: la app ya no abre el box ni lo cuenta como trabajo pendiente. La clase `AddProductProcessor`, el modelo y su adaptador siguen (marcados como retirados) hasta que #44 retire la cola vieja.
- Los productos pendientes **cuentan para cerrar sesión** (`PendingUploads.products`): decisión del orquestador del 21/12/2026. Un producto rechazado cuenta y pide «Reintentar».

## El trabajo

| Campo | Valor |
|---|---|
| `id` | UUID v7 nuevo por cada producto agregado: es la clave de idempotencia (`p_client_local_id`) |
| `type` | `product` (carril de datos) |
| `ownerId` | el piletero que lo agregó: solo se envía con su sesión |
| `dependsOn` / `group` | ninguno: el reporte ya está en el servidor y cada producto se ve como un «Producto agregado» propio en la pantalla «Sincronización» |
| `payload` | `p_reporte_id`, `p_item_id`, `p_cantidad_usada`, `p_nombre_snapshot`, `p_marca_snapshot`, `p_added_at` (UTC, con zona) |

`SupabaseJobTransport` llama a `pileteria.add_product_to_report` y agrega `p_client_local_id` = id del trabajo. Un reintento viaja con la misma clave, así que el servidor responde «ya estaba» y no suma dos veces.

## Qué pasa cuando falla

- **Sin red / 5xx / tiempo agotado**: el trabajo queda pendiente y reintenta con espera creciente (15 s a 5 min), **sin límite de intentos** (D-29).
- **`EXPIRED`, `NOT_OWNER`, `REPORT_NOT_FOUND`, `INVALID_ITEM`**: queda `inválido`. La pantalla «Sincronización» (`SyncView`, #72) lo muestra con «Reintentar» y «Descartar», **pero todavía no se abre desde ninguna pantalla** (la cablea M-39b / #73). Hasta entonces, un producto rechazado cuenta para el bloqueo de cerrar sesión (`needAttention`) y no hay dónde reintentarlo ni descartarlo: «Cola de Envío» solo lista la cola vieja de reportes. Hueco aceptado, igual que P3/P4 de la decisión del orquestador del 21/12/2026 (la app no está en producción); **M-39b tiene que estar hecho antes de volver a publicar la app**. Guarda: `test/infra/sync/jobs/cambio_de_via_productos_qa_test.dart` («salida para un producto rechazado», omitido hasta M-39b).
- **Sesión vencida**: el motor se detiene hasta que haya sesión; nada se envía a nombre de otro usuario.
- **El motor no arrancó** (`sl.syncRuntime == null`) o el almacén falla al guardar: `addProductToReport` devuelve una falla y la pantalla muestra «No pudimos guardar el producto en este momento. Cerrá y volvé a abrir la app, y probá de nuevo.» No se avisa «agregado» ni se pierde nada en silencio.

## Pruebas

- `test/infra/sync/jobs/product_job_enqueuer_test.dart`: encolado, ids, hora UTC, fallas y, de punta a punta con el motor y el transporte reales, reintento con la misma clave tras 7 errores de red, rechazo definitivo, otro usuario y «ya estaba».
- `test/infra/sync/jobs/cambio_de_via_productos_test.dart`: guardas de que el worker no lo registra y de que nadie escribe la cola vieja; el conteo y los textos de cerrar sesión.
- `test/infra/sync/pending_uploads/storage_pending_uploads_reader_test.dart`: los productos cuentan y bloquean.
