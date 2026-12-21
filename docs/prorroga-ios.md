# Prórroga de iOS al salir de la app y aviso «quedan N fotos»

Implementa M-38a (SYNC-31, `sync-mobile.md` §5.11 y §8.5). Es solo la parte nativa y su API Dart: **no depende del motor de subida**. Quien lo conecte al motor (M-38b) usa `BackgroundGrace` y le pasa la cuenta de fotos.

## Qué es y qué no es

Al salir de la app, iOS deja terminar lo que está en curso durante unos 30 segundos (Apple no documenta cuánto) si la app pide una tarea de segundo plano (`beginBackgroundTask`). Eso es la **prórroga**. No sube nada: solo evita que iOS congele el proceso mientras el motor termina la foto en curso. Sin prórroga en curso no hay forma general de seguir subiendo fuera de la pantalla (esa es la fase 2 de iOS, que no se arranca).

## Quién hace qué

| Pieza | Dónde | Qué hace |
|---|---|---|
| `BackgroundGrace.swift` | `ios/Runner/` | Pide y cierra la prórroga, **atiende su vencimiento**, muestra el aviso local y avisa a Dart. Se crea en `AppDelegate`. |
| `BackgroundGrace` | `lib/infra/sync/background_grace/` | API Dart: `request`, `updateRemaining`, `release`, `signals`. Las acciones se ejecutan de a una y en orden. |
| `BackgroundGraceGateway` | idem | Puerto hacia la plataforma: `MethodChannelBackgroundGraceGateway` (iOS) o `NoopBackgroundGraceGateway`. |
| `PendingPhotosNotice` | idem | El texto del aviso, que Dart arma y le deja al nativo con cada cambio de la cuenta. |
| `AppBackgroundGrace.instance()` | idem | La instancia única de la app. |

Canal: `com.gustagua.gpg/background_grace` (mismo valor en los dos lados). Dart → nativo: `begin`, `update`, `end`, cada uno con `{remainingPhotos, title, body}`. Nativo → Dart: `ending` y `expired`.

## El vencimiento se atiende en nativo

Cuando la prórroga vence, iOS llama al `expirationHandler` y, si la tarea no se cierra ahí mismo, mata la app. Dart puede estar ocupado o congelado, así que **el handler no le pregunta nada a Dart**: muestra el aviso (si quedan fotos), le avisa `expired` sin esperar respuesta y cierra la tarea (`endBackgroundTask`), todo en el mismo hilo y antes de volver.

Además, `warningLeadSeconds` (5 s) antes del vencimiento, el nativo manda `ending` a Dart para que el motor corte limpio y deje el trabajo en curso como **pendiente** (no «en vuelo»). La cuenta regresiva sale de `backgroundTimeRemaining` y solo corre con la app ya en segundo plano.

## Aviso local «quedan N fotos»

- **Una sola por salida**: el nativo recuerda que ya lo mostró desde el último `begin` (una salida nueva = un `begin` nuevo con la tarea anterior cerrada), y además usa siempre el mismo identificador (`com.gustagua.gpg.pendingPhotos`): un segundo aviso reemplazaría al primero, no se sumaría.
- **Cuándo sale**: al vencer la prórroga con fotos pendientes, o cuando Dart suelta la prórroga (`release`) con fotos pendientes y la app sigue fuera de pantalla. Con 0 fotos, no sale.
- **Texto**: «Quedan 3 fotos por enviar» / «Abre la app para terminar de enviarlas.» (singular: «Queda 1 foto por enviar»). Dice qué pasa y qué hacer. Textos nuevos: mapa §2: textos y avisos.
- **Al volver a la app** se quita el aviso entregado: ya no sirve.
- Necesita el permiso de notificaciones de iOS, que la app pide con el resto de las notificaciones (`PushNotificationService`). Sin él, el aviso no se ve y la prórroga funciona igual.

## Reglas

- **Si iOS no da la prórroga**, `request` devuelve `false`, deja una advertencia en el log y la subida sigue sin ella. Nunca lanza.
- **Doble pedido** (doble toque, dos salidas seguidas): hay una sola prórroga; el segundo pedido solo actualiza la cuenta.
- **`release` es idempotente**: sin prórroga en curso, o ya vencida, no hace nada.
- El pedido hay que hacerlo con la app ya en segundo plano (`AppLifecycleState.paused`): en pantalla iOS no corre la cuenta regresiva.

## Al salir con el motor (M-38b)

`SyncRuntime(backgroundGrace:)` (solo iOS: `ServiceLocator._startSyncRuntime`) crea un `SyncExitGrace` (`lib/infra/sync/runtime/sync_exit_grace.dart`) que coordina el motor con la prórroga:

1. **Salir** (`AppLifecycleState.paused` → `SyncRuntime.appPaused()`): cuenta lo pendiente del usuario; si hay algo, `BackgroundGrace.request(remainingPhotos:)`. Después dispara un ciclo y espera a que no quede nada corriendo. Con una foto ya en el aire, un dato nuevo sale antes que la foto siguiente (el motor mira el carril de datos en cada vuelta; ver `carriles_test` y `corte_limpio_test` del paquete). Cada vez que baja lo que falta, el aviso nativo recibe la cuenta nueva (`updateRemaining`). Al terminar, `release(remainingPhotos:)` con las fotos que quedaron.
2. **«Ya casi» (`ending`) o «venció» (`expired`)**: `SyncEngine.interrupt()`. El trabajo que viaja vuelve a `pendiente` sin gastar un intento (nunca queda `en vuelo`), no sale ningún trabajo más y los disparos no arrancan ciclos hasta volver. El envío cortado no se espera: si el transporte todavía lo estaba subiendo, su resultado se ignora; si llegó a terminar en el servidor, el próximo envío recibe «ya estaba» (lo peor es repetir una foto). Cuando el aviso llega `expired` sin `ending` (Dart ocupado), el corte es el mismo.
3. **Volver** (`SyncRuntime.appResumed()`): `SyncEngine.resume()` antes del disparo «volvió a primer plano», y se suelta la prórroga sin aviso. Un `ending` que llegue después de volver no corta nada.
4. **Si el sistema no da la prórroga** (o no es iOS): salir es lo de siempre, sin corte.

Tests: `test/infra/sync/runtime/sync_exit_grace_test.dart` (motor real con dobles) y `packages/sync_engine/test/engine/corte_limpio_test.dart` (el corte del motor).

## Pantalla encendida en «Sincronización»

`SyncView` va envuelta en `KeepScreenOn` (`lib/presentation/widgets/keep_screen_on.dart`), que pide la pantalla encendida a `ScreenAwake` (`lib/infra/screen/screen_awake.dart`, cuenta de pedidos: dos pantallas no se pisan) mientras está abierta. Son unas líneas nativas, sin plugin (sync-mobile.md §5.14): Android `FLAG_KEEP_SCREEN_ON` en `MainActivity.kt` e iOS `isIdleTimerDisabled` en `AppDelegate.swift`, canal `com.gustagua.gpg/keep_screen_on` (`enable`/`disable`). Si la plataforma falla, la pantalla se apaga sola como siempre y queda en el log.

## Prueba en un teléfono (pendiente)

El código nativo no se puede compilar ni probar desde el entorno de desarrollo (Linux, sin Xcode). Se prueba en un iPhone con una compilación de Codemagic:

1. Pedir la prórroga con 3 fotos (`AppBackgroundGrace.instance().request(remainingPhotos: 3)`) y salir de la app: ¿llega `ending` unos 5 s antes del final y, al vencer, aparece **una** notificación «Quedan 3 fotos por enviar»?
2. Soltar con fotos pendientes estando en segundo plano: ¿aparece la notificación? Volver a la app: ¿se quita?
3. Salir y volver varias veces: ¿nunca hay más de una notificación?
4. Sin permiso de notificaciones: la app no falla.
5. Con la pantalla «Sincronización» abierta, ¿el teléfono deja de bloquearse solo? Al salir de ella, ¿vuelve a bloquearse?
6. Con una foto grande en el aire, salir y esperar el vencimiento: ¿la foto queda `pendiente` y sube completa al volver? ¿Aparece **una** notificación «Quedan N fotos»?
7. Medir cuánto dura la prórroga en la práctica (dato para decidir la fase 2, SYNC-34).
