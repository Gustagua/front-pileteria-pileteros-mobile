# GPG Mobile - Delta Sync de catálogos

Cómo se mantienen al día los catálogos del teléfono (hoteles, piscinas, propiedades, tareas, mediciones, productos, marcas, categorías y unidades) sin volver a bajarlos enteros cada vez. El detalle del lado teléfono está en [`bajada-de-catalogos.md`](bajada-de-catalogos.md) (SYNC-28) y el del servidor en `backend-supabase:docs/sync-catalogos.md` (SYNC-14).

> **Este documento describía un diseño por eventos que no es el que se construyó** (un canal de Realtime por cuenta, versiones secuenciales por evento, una cola de eventos con detección de huecos y un trabajo de «fallback» cada 6 horas). Nada de eso existe en la app: no hay `CatalogEventSubscriber`, ni suscripción de Realtime para catálogos, ni tarea periódica. Lo vigente es lo que sigue.

## Objetivos (siguen siendo los mismos)

- No vaciar y rellenar los catálogos (`clear() + refill()`): nunca hay un instante sin catálogo.
- Pocas llamadas a Supabase (RNF3): se pide solo lo que cambió.
- Idempotencia: aplicar dos veces el mismo cambio no rompe nada (alta y cambio son «guardar», baja es «borrar si existe»).
- Funcionar sin red: el teléfono usa su copia y se actualiza cuando hay red.

## Cómo funciona hoy

```
 Servidor                                              Teléfono
 triggers → pileteria.sync_changes                     ciclo del motor (tras subir)
            │                                              │
            │   pileteria.get_catalog_changes(cursor, límite)
            │<─────────────────────────────────────────────┤  CatalogDownloadTask
            │   {cambios, hay_mas, cursor}  o  {bajar_todo}│
            ├─────────────────────────────────────────────>│  aplica la página y RECIÉN
            │                                              │  ahí guarda el cursor
```

- **Registro de cambios**: cada cambio de un catálogo deja una fila en `pileteria.sync_changes` (la escriben triggers). El servidor lo entrega con **su** cursor opaco (`xmin_w:id`), no con la hora del teléfono; un piletero solo ve lo que su RLS le deja ver.
- **Lectura con cursor**: `pileteria.get_catalog_changes(p_cursor, p_limit)`, páginas de 500. Si dice `hay_mas`, el teléfono pide otra página sin esperar. Si el cursor falta, es muy viejo (más de 90 días) o inválido, la respuesta es `bajar_todo` y el teléfono descarga todo a memoria y reemplaza al final.
- **Cuándo corre**: como tarea del ciclo del motor de sincronización, después de subir, con los mismos disparadores (abrir la app, volver a primer plano, recuperar la red, iniciar sesión, encolar, «Sincronizar ahora»). A lo sumo una vez cada 5 minutos, salvo pedido del piletero o cambio de usuario ([`cableado-del-motor.md`](cableado-del-motor.md)). No hay tarea de fondo ni temporizador de 6 horas.
- **El cursor solo avanza después de aplicar**: una lectura que falla no lo mueve, así que el cambio llega en la bajada siguiente (T-20).
- **Bajas**: se aplican (se saca el dato del teléfono). Dar de baja con `activo = false` también.
- **Dueño**: lo bajado queda asociado al usuario; si entra otro, se descarta el catálogo anterior con su cursor y se baja el del nuevo.
- **«Forzar resincronización»** (Configuración): pide `bajar_todo`; sin red o con un corte, no toca nada.

## Qué se guarda en el teléfono

`SyncStateModel` (box `sync_state`): por catálogo, cuándo se bajó por última vez y, para la bajada con cursor, la fila `__bajada_de_catalogos__` con el cursor y el dueño. Los catálogos viven en un box por tipo ([`offline-storage.md`](offline-storage.md), [`schema-local.md`](schema-local.md)).

## Qué no hace

- No usa Supabase Realtime para catálogos. (Realtime solo lo usan las notificaciones dentro de la app: [`notifications-inapp.md`](notifications-inapp.md).)
- No hay una versión por evento ni una cola de eventos en el cliente: el cursor del servidor reemplaza a ambas.
- No hay fallback periódico de 6 horas: el cursor viejo (90 días sin conectarse) devuelve `bajar_todo`.

## Pendiente conocido

Marcar «dado de baja» lo que todavía usa un borrador o un trabajo pendiente, en vez de borrarlo, se pidió en la auditoría (§5.12) y no está hecho: hoy una baja se aplica tal cual (ver el cierre de [`bajada-de-catalogos.md`](bajada-de-catalogos.md)).

## Pruebas

`test/data/catalog/`, `test/infra/sync/catalog_sync_engine_test.dart` y `packages/sync_engine/test/engine/tareas_de_ciclo_test.dart`.
