# Feature: Registro de Visitas a Hoteles (Entradas/Salidas)

Cómo registra el piletero a qué hora llegó a un hotel y a qué hora se fue, también sin señal. Las historias son HU-M-05 a HU-M-08 (`docs/historias/gpg-mobile.md` de `docs-organizacion`); la vista de supervisor, HU-M-16.

> Este documento era el RFC del diseño (febrero de 2026), con una tabla `pileteria.visitas`, una cola propia de Hive y una tarea de Workmanager. **Nada de eso es lo que quedó.** Lo vigente está abajo; el sistema viejo y la cola se retiraron ([`cambio-de-via-visitas.md`](cambio-de-via-visitas.md), [`sin-cola-vieja.md`](sin-cola-vieja.md)).

## Qué hace

- **Entrada** (HU-M-06): «Registrar Entrada» con la hora actual (editable, siempre del día), «Confirmar Entrada». La visita se guarda en el teléfono y se encola; el servidor la ve en cuanto hay red. Si hay una visita abierta en otro hotel, la app no deja entrar a otro; el aviso «Visita activa en otro hotel» ofrece «Registrar salida» (mobile#149): con el hotel disponible abre sus piscinas con el aviso de salida, y si ya no está disponible pide directamente la hora.
- **Durante la visita** (HU-M-07): tarjeta «Visita en curso» (duración, «Entrada: HH:mm», «Salida pendiente») y progreso de las piscinas. Volver atrás abre la salida.
- **Salida** (HU-M-08): «Registrar Salida» (hora editable, no anterior a la entrada ni futura). Con piscinas sin iniciar o borradores sin enviar, sale el aviso «Salida con pendientes»: nunca se borran borradores sin avisar ([`salida-con-borradores.md`](salida-con-borradores.md)). Si el hotel se borró o se desasignó durante la visita, sigue en la lista y solo deja registrar la salida, sin borrar borradores ([`bajada-de-catalogos.md`](bajada-de-catalogos.md)).
- El supervisor recibe un aviso de entrada y de salida (lo dispara el servidor; ver `backend-supabase`).
- **No hay GPS**: la app no pide ubicación. La RPC acepta latitud y longitud opcionales y hoy no se envían.

## La clave: `visita_id`

La entrada y la salida son dos registros que comparten un `visita_id` (UUID v4 que genera la pantalla al registrar la entrada, `VisitaViewModel`). La clave de idempotencia es `(visita_id, tipo)` (`entrada` / `salida`): repetir cualquiera de las dos no duplica nada.

## Cómo viaja

1. `VisitaViewModel` llama a `QueuedVisitaRepository` (`lib/data/repositories/queued_visita_repository.dart`), que **siempre encola** (no hay inserción directa) por `VisitaJobEnqueuer` (`lib/infra/sync/jobs/visita_job_enqueuer.dart`) y guarda la visita en el caché local (`visita_state_box`, modelo `VisitaActiva`).
2. Son dos trabajos del motor, en el carril de datos: `visit-entry-<visitaId>` y `visit-exit-<visitaId>`. La salida **espera a su entrada** (`dependsOn`) si la entrada sigue en el almacén. Mismos ids ante un doble toque: un solo trabajo.
3. El transporte (`SupabaseJobTransport`) llama a la RPC **`pileteria.registrar_ingreso`** con `p_visita_id`, `p_tipo`, `p_cuenta_id`, `p_timestamp` (UTC con zona), `p_registrado_offline` y, si hubiera, `p_latitud` / `p_longitud`. Contrato del servidor: `backend-supabase:docs/registrar-ingreso.md` y `docs/contrato-sync.md` §5 de `docs-organizacion`. Se escribe en la tabla `pileteria.ingresos`.
4. Sin red, 5xx o conflicto de serialización: el trabajo reintenta con espera creciente (15 s a 5 min), **sin límite de intentos** ([`retry-system.md`](retry-system.md)). `entrada_pendiente` también se reintenta. `hotel_no_asignado`, `valor_fuera_de_rango`, `dato_repetido` y un rol sin permiso dejan el trabajo `inválido`, visible en la pantalla «Sincronización» con «Reintentar» y «Descartar» ([`pantalla-sincronizacion.md`](pantalla-sincronizacion.md)).
5. Mientras la entrada o la salida no estén confirmadas por el servidor, **el caché local manda** sobre lo que diga el servidor al mostrar la visita activa; con la confirmación, vale el servidor.
6. Una visita pendiente cuenta para el bloqueo de cerrar sesión ([`cierre-de-sesion.md`](cierre-de-sesion.md)).

Los disparos: al registrar la entrada o la salida, `SyncRequester.notifyJobEnqueued()` pide un ciclo al motor, respetando la espera de lo que falló hace poco ([`cableado-del-motor.md`](cableado-del-motor.md)).

## Qué pasa cuando falla

- **El motor no arrancó o el almacén no guarda**: la entrada devuelve una falla con un aviso que dice qué pasó y qué hacer, y la visita no queda abierta en el teléfono. Una salida que no se pudo guardar deja la visita abierta para reintentar.
- **Sesión vencida**: el motor se detiene hasta que haya sesión; nada sale a nombre de otro usuario.

## Archivos

| Archivo | Qué hace |
|---|---|
| `lib/presentation/features/pools/viewmodels/visita_viewmodel.dart` | Estado de la pantalla, genera el `visita_id`, pide el ciclo |
| `lib/presentation/features/pools/views/check_in_bottom_sheet.dart`, `check_out_bottom_sheet.dart`, `visita_active_card.dart` | Entrada, salida y tarjeta «Visita en curso» |
| `lib/data/repositories/queued_visita_repository.dart` | Encola, mantiene el caché local y decide quién manda |
| `lib/data/repositories/visita_repository_impl.dart` | Lecturas del servidor (visita activa, historial, por rango, por cuenta) |
| `lib/infra/sync/jobs/visita_job_enqueuer.dart` | Arma los trabajos de entrada y salida |
| `lib/infra/cache/visita_state_cache.dart` | `VisitaActiva`: la visita abierta, para mostrarla sin red |

## Pruebas

`test/infra/sync/jobs/visita_job_enqueuer_test.dart`, `test/data/repositories/visita_repository_test.dart`, `test/infra/sync/jobs/cambio_de_via_visitas_test.dart` y las del aviso de salida en `test/presentation/features/pools/` (ver [`cambio-de-via-visitas.md`](cambio-de-via-visitas.md) y [`salida-con-borradores.md`](salida-con-borradores.md)).

## Qué no es parte de esta feature

- La vista del supervisor («Visitas activas» y «Completadas hoy», HU-M-16) lee del servidor: `lib/presentation/features/notifications/` ([`notifications-inapp.md`](notifications-inapp.md)).
- No se migraron las visitas del sistema anterior (decisión «Usuarios hoy», 18/12/2026: no hay nadie usando la app).
