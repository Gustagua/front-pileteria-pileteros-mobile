# Cierre de sesión y sesión única (SYNC-27, mobile#35)

Cubre D-11 (worker token), D-13 (cerrar sesión no limpia nada) y D-30 (sesión sin red) de `sync-mobile.md` (§5.9, §6.7). Decisión de Cristian (18/12/2026, «Cerrar ses.»): **no se puede cerrar sesión mientras haya reportes o fotos sin enviar** (los productos agregados y las visitas cuentan desde que salen por el motor nuevo).

## Qué hace «Cerrar Sesión» (Configuración)

`RequestSignOutUseCase` (`lib/application/usecases/auth/`), en este orden:

1. **Mira lo pendiente** (`PendingUploadsReader`, implementado por `StoragePendingUploadsReader`):
   - cola vieja de reportes, leída **desde disco** (`refreshFromDisk`, porque la tarea de fondo escribe en otro proceso): cuenta lo que no está `completed` y las fotos que faltan subir;
   - almacén del motor nuevo: trabajos `pending`, `inFlight` e `invalid` del usuario actual (reportes, fotos, **productos agregados** desde #33 y **visitas** desde #34; una visita cuenta una vez aunque tenga entrada y salida pendientes);
   - un producto rechazado cuenta y bloquea; se reintenta o se descarta en la pantalla «Sincronización» (M-39b, mobile#73): ver `cambio-de-via-productos.md`;
   - la cola vieja de visitas ya no se lee: las visitas cuentan desde que pasaron al motor (#34). Decisión del orquestador, 21/12/2026 (P2).
2. Si queda algo: avisa («Tenés 2 reportes y 5 fotos sin enviar. Conectate a internet para que se envíen y después cerrá sesión.») y no hace nada más. Un solo botón, sin forma de seguir. Los rechazados agregan «abrí «Sincronización» y tocá «Reintentar»», y el aviso suma el botón «Ver lo pendiente», que abre esa pantalla (mobile#73).
3. Si no se pudo leer alguna cola: también bloquea («ante la duda se bloquea»).
4. Sin nada pendiente: confirma, **da de baja el token de notificaciones** (`public.unregister_push_token`, con la sesión todavía viva) y recién ahí cierra la sesión. Sin red, la baja falla, se deja en el log y el cierre sigue (pendiente P1).

Se vuelve a mirar al confirmar: si entró algo mientras tanto, se bloquea. `SignOutController` deja un solo pedido a la vez (doble toque) y siempre vuelve a habilitar el botón.

## Los borradores no se borran al cerrar sesión

Cada borrador tiene dueño y solo lo ve quien lo creó: ver `borradores-con-dueno.md` (mobile#102). Cerrar sesión no toca los borradores (no bloquean el cierre ni se limpian); los vuelve a ver el mismo usuario al entrar.

## Dueño por trabajo (T-13)

Cada trabajo del motor nuevo guarda su `ownerId` y solo se envía con la sesión de ese usuario; los de otro quedan apartados, sin enviar ni borrar (`packages/sync_engine/test/engine/duenio_test.dart`). La cola vieja de reportes no tenía dueño: desde el cambio de vía (#42) los reportes y sus fotos son trabajos del motor, cada uno con su dueño, y la cola vieja ya no se lee al cerrar sesión (pendiente P4, cerrada).

## Sin worker token en el cliente (D-11)

El cliente ya no llama a `issue-worker-token` ni a `exchange-worker-token`: no hay emisión al iniciar sesión, canje al perder la sesión ni temporizador de renovación. La sesión la renueva **solo el SDK**. Los teléfonos que guardaron el token viejo lo borran al arrancar con sesión, al iniciar sesión y al cerrarla (`WorkerAuthStorage.purgeLegacyWorkerToken`). Guardas: `test/infra/auth/sin_worker_token_test.dart`. Retirar las funciones y la tabla del servidor es un cambio de backend, para cuando ninguna versión instalada las llame (§6.7).

## Sin señal no se cierra la sesión (D-30)

Ya estaba resuelto en #25 (`isNetworkAuthFailure`, test T-24 en `test/data/repositories/auth_repository_offline_test.dart`). Con el worker token fuera, un `signedOut` o un `tokenRefreshed` sin sesión del SDK pasan a `AuthState.unsynced` (modo sin conexión) sin tocar nada local.
