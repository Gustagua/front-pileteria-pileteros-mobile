# Bajada de catálogos con el cursor del servidor (SYNC-28)

Cómo el teléfono se entera de que un catálogo cambió: hoteles, piscinas, propiedades, tareas, mediciones, marcas, unidades y productos. Cubre los defectos D-23, D-24 y D-25 de la auditoría de sincronización (§5.12, §8.4). Reemplaza lo que decía [`delta-sync.md`](delta-sync.md) sobre la marca de hora del teléfono y las versiones por catálogo. El lado del servidor es SYNC-14 (`backend-supabase:docs/sync-catalogos.md`).

## Cuándo corre

Dentro del ciclo del motor de sincronización, **después de subir**, con los mismos disparadores: abrir la app, volver a primer plano, recuperar la red, iniciar sesión, encolar y «Sincronizar ahora». Es una tarea del ciclo (`SyncCycleTask`, `packages/sync_engine`) que arma `CatalogDownloadTask` (`lib/infra/sync/catalog/`).

- Como máximo **una vez cada 5 minutos**, salvo que el piletero lo pida («Sincronizar ahora», sesión nueva) o cambie el usuario.
- Una bajada que falló se reintenta con el próximo disparo. Solo los disparos muy seguidos (encolar, temporizador de reintento) esperan 30 s después de un fallo.
- No corre si la subida se cortó (sin red, 401, 429) ni con el motor cortado. Un error de la bajada no cambia lo que se subió.
- Antes corría una sola vez por arranque, ignoraba el resultado y, si no había sesión, no volvía a intentarse (D-25). `SyncEngine` (`lib/infra/sync/sync_engine.dart`) ya no se despierta solo: es la fachada que pide, revisa red y sesión y avisa el estado a las pantallas.

## El cursor

El servidor entrega los cambios con **su** cursor (`pileteria.get_catalog_changes`), no con la hora del teléfono. El teléfono lo guarda como texto opaco en `sync_state` (fila `__bajada_de_catalogos__`, junto con el dueño) y **solo después de aplicar todos los cambios de la página**.

- Una lectura que falla (red, tiempo agotado, sesión, respuesta ilegible) lanza y **no avanza** el cursor: el cambio llega en la bajada siguiente (T-20). Nunca se devuelve «lista vacía» para tapar un error.
- Páginas de 500 cambios; si el servidor dice `hay_mas`, pide la siguiente sin esperar. Si falla la segunda, queda guardado el avance de la primera.
- `bajar_todo` (sin cursor, cursor viejo o inválido): baja **todos** los catálogos a memoria y recién después los reemplaza (guarda lo nuevo y borra lo que sobra; nunca hay un instante sin catálogo). Sigue desde el cursor que trajo la respuesta.
- Las lecturas completas se paginan de a 1.000 filas hasta una página vacía (el servidor corta cada respuesta en su `max_rows`).

## Qué se aplica

- Alta y cambio: se guardan. **Baja** (`D`) y dar de baja (`activo = false` en lo que la bajada completa trae solo activo): se sacan del teléfono. Borrar una piscina saca también sus relaciones.
- Asignar o quitar un hotel (`user_cuentas`): se vuelven a bajar los hoteles, las piscinas y sus relaciones (las piscinas de un hotel recién asignado no se vuelven a emitir como cambios). Esa bajada reemplaza a los cambios de esos catálogos de la misma página.
- Un cambio con datos que el teléfono no puede leer no se saltea (se perdería): se baja todo y se sigue.

## «Forzar resincronización»

Pide al servidor bajar todo, descarga a memoria y reemplaza al final. **Sin red, o con un corte a mitad de la descarga, no toca nada**: ni el catálogo ni el cursor. La pantalla de Configuración dice cómo salió («Catálogos actualizados.» o qué pasó y qué hacer).

## Cambiar de usuario

Lo bajado se guarda con el usuario al que pertenece. Si entra otro (al sincronizar o al preguntar si hay datos para Home), se **descarta el catálogo anterior** con su cursor y se baja el del nuevo; el cursor de uno no sirve para otro porque lo que ve cada uno depende de su RLS. Si el usuario cambia a mitad de una descarga, lo descargado no se guarda.

Datos de una versión vieja de la app (sin dueño ni cursor) se conservan para usarlos sin red; la primera bajada completa los reemplaza y registra el dueño.

## Tests

`test/data/catalog/` (servidor falso con registro de cambios y almacén Hive real), `test/infra/sync/catalog_sync_engine_test.dart` y, para la tarea del ciclo, `packages/sync_engine/test/engine/tareas_de_ciclo_test.dart`.

## «Dado de baja» (mobile#146)

Lo que el servidor saca (un borrado, una baja o un hotel que deja de estar asignado) y todavía nombra un borrador o un envío sin confirmar **no se borra del teléfono**: piletas, hoteles, tareas y productos quedan en su caja con una marca en `catalog_retired_box` (`CatalogRetention`, `lib/data/datasources/impl/catalog_retention.dart`).

- **Quién nombra**: los borradores con datos (de todos los usuarios del teléfono) cuyo reporte no está confirmado ni descartado, los trabajos de la cola que no están `done` y las visitas abiertas (mobile#149, `CatalogReferenceReader`). Una pileta nombrada nombra también a su hotel. Si no se puede leer, no se borra nada.
- **Hotel de la visita abierta** (mobile#149): sigue en la lista de hoteles con «Este hotel ya no está disponible» y solo ofrece «Registrar salida» (hora y confirmar, sin el paso de borradores, que quedan con su aviso). Si la lista de piscinas estaba abierta, pasa a mostrar lo mismo. Registrada la salida, se puede entrar a otro hotel aunque el envío siga pendiente; el hotel se borra cuando ya nada lo nombra.
- **No se ofrece para trabajo nuevo**: las listas de hoteles, piletas, tareas y productos lo dejan afuera.
- **Borrador**: se abre desde el aviso de arriba de la lista de hoteles (o desde la pileta, si sigue en la lista) con sus datos, sin editarlos, y con «Exportar» y «Descartar» (con confirmación). Los borradores que una salida descarta juntos no incluyen a estos.
- **Textos**: de una pileta o un hotel el teléfono no distingue un borrado de una desasignación, así que dice «ya no está disponible»; de una tarea o un producto, «ya no está en el sistema».
- **Envío rechazado**: «Sincronización» muestra el mismo motivo, con «Exportar» y «Descartar» (sin «Reintentar»). Si el servidor dice el motivo exacto (`pileta_no_asignada`, `hotel_no_asignado`), se muestra ese.
- **Cuenta desactivada** (`cuenta_desactivada`, backend-supabase#103): el envío queda inválido, con su aviso, y lo cargado sigue en el teléfono.
- **Cuándo se borra**: cuando ya nada lo nombra (al descartar el borrador, o en el ciclo siguiente: `CatalogReleaseTask`). Si el servidor lo vuelve a mandar, se saca la marca.
