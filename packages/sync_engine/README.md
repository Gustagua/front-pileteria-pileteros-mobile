# sync_engine

Motor de sincronización del mobile de pileteros: **modelo de trabajo, puertos, suite de contrato del almacén, dobles en memoria y el núcleo del motor** (el ciclo portado de Colportores y recortado). Los contratos permiten programar el almacén, el transporte, la sesión, el subidor y la pantalla en paralelo; el motor los usa sin conocer a ninguno.

Dart puro: **no importa Flutter ni nada de la app** (lo verifica `test/boundaries_test.dart`). Esa frontera permite mudarlo a `lib-core` cuando haya un segundo consumidor. Declara la misma versión de Dart que el mobile (`>=3.9.0 <4.0.0`) y corre con `dart test`, sin emulador.

```
cd packages/sync_engine
dart pub get && dart analyze && dart test
```

`bin/check.sh` del repo lo corre al final, así que también lo corre CI.

## El trabajo (`SyncJob`)

Cada cosa que hay que subir es un trabajo. El modelo es completo y fijo; los nombres persistidos (`wireName`) no cambian nunca.

| Campo | Qué es |
|---|---|
| `id` | Lo genera el teléfono. Clave de idempotencia: encolar dos veces el mismo id deja un solo trabajo |
| `type` | `report`, `photo`, `product`, `visitEntry`, `visitExit` |
| `lane` | `data` (llamadas chicas) o `photos`; por defecto el del tipo |
| `ownerId` | Usuario que lo creó: solo él lo envía |
| `sequence` | Orden de salida. La asigna el almacén al encolar, solo crece y no se reutiliza (no depende del reloj) |
| `dependsOn` | Ids que tienen que estar `done` antes; se declaran al encolar |
| `state` | `pending`, `inFlight`, `done`, `invalid` (esperar a otro es un `pending` con dependencias sin cumplir) |
| `attempts`, `nextAttemptAt` | Para espaciar reintentos y avisar; nunca para abandonar |
| `group`, `payload`, `lastError`, `result`, `createdAt`, `inFlightSince`, `finishedAt` | Mostrar en conjunto, comando en JSON, último error, lo que devolvió el servidor, y fechas (solo datos, en UTC) |

`SyncJob.toJson/fromJson` es el formato para persistir. Un `NewJob` es lo que entra al almacén.

## Los puertos

| Puerto | Qué hace | Doble en memoria |
|---|---|---|
| `JobStore` | La cola persistente (`HiveJobStore`, mobile#30) | `InMemoryJobStore` |
| `JobTransport` | Envía un trabajo y devuelve un `JobResult` ya clasificado: `JobDone`, `JobRetry`, `JobInvalid`, `JobNeedsSession`, `JobThrottled` | `FakeJobTransport` (respuestas guionadas, envíos colgados, avance) |
| `SyncClock` | Hora y esperas | `FakeClock` (`SystemClock` es el real) |
| `SessionPort` | Usuario actual y cambios | `FakeSession` |
| `ConnectivityPort` | Si hay red y de qué tipo (`NetworkKind`: `none`, `wifi`, `mobile`, `other`); es un disparador, no una verdad | `FakeConnectivity` |
| `SyncProgressPort` | Avisos de avance (`SyncProgress`): los lee la pantalla y lo nativo | `InMemorySyncProgress` |
| `SyncTriggerPort` | Disparadores: abrir, volver, red, encolar (más sesión y «Sincronizar ahora») | `InMemorySyncTriggers` |

`NetworkTriggerBridge` une la conectividad con los disparadores: avisa `networkRestored` cuando vuelve la red o cambia el tipo de red con red de por medio (de datos móviles a Wi-Fi libera las fotos con «solo Wi-Fi»); no avisa al perderla ni al arrancar. La falta de red nunca cierra la sesión (D-30).

En la app, los adaptadores reales están en `lib/infra/sync/adapters/`: `SupabaseSessionPort` (solo mira el cliente de auth del SDK; un token de acceso vencido pero renovable no es «sin sesión») y `PluginConnectivityPort` (`connectivity_plus`).

El motor no conoce Supabase ni R2: el transporte decide por tipo cómo enviar (una RPC o un archivo con la dirección firmada que devuelve Supabase).

## La suite de contrato del almacén

```dart
import 'package:sync_engine/testing.dart';

void main() {
  runJobStoreContract('hive', create, dispose: dispose, reopen: reopen);
}
```

La corren el doble en memoria y el `HiveJobStore`. Con `reopen` prueba además que todo (secuencia incluida) sobrevive a reabrir.

Reglas que fija: encolar es idempotente por id y en lotes atómicos; las dependencias tienen que existir al encolar; `claimReady` entrega por secuencia solo lo del dueño, con dependencias hechas y espera vencida; los `sin sesión` y `429` no suman intentos; descartar arrastra a los dependientes; lo hecho no se purga mientras otro lo espere.

Si #28 o #29 cambian el modelo o un contrato, actualizan también los adaptadores ya mergeados.

## El motor (`SyncEngine`)

```dart
final engine = SyncEngine(
  store: store, transport: transport, session: session,
  clock: const SystemClock(), progress: progress, triggers: triggers,
);
await engine.syncNow();        // «Sincronizar ahora»
await engine.flush();          // al pasar a segundo plano
final failed = await engine.errorQueue();
```

Es el núcleo del motor de Colportores portado sobre estos puertos. Sin respaldo a Drive, sin bajada por filas, sin tiempo real, sin cifrado. Qué conserva:

| Garantía | Cómo |
|---|---|
| Un ciclo a la vez | Un disparo durante un ciclo se anota y corre uno más al terminar. «Sincronizar ahora» espera su turno y corre el suyo |
| Nada queda en vuelo | El primer ciclo devuelve a `pending` todo lo `inFlight` (el proceso arrancó); los siguientes, lo que pasó 10 min. Un error inesperado del transporte devuelve el trabajo a `pending` antes de propagarse |
| Sin sesión no es un error del trabajo | 401: `pending` sin sumar intentos, corta el ciclo y deja `unauthorizedSince` (aviso `needsSession`). Solo un ciclo que funcionó lo limpia: quedarse sin red no |
| 429 frena toda la subida | Hasta el `Retry-After` (tope 60 s; sin encabezado, 5 s), en memoria; el motor despierta solo al vencer, a lo sumo un intento por espera. Un reloj que retrocede no la alarga |
| Una falla pasajera es del trabajo | `JobRetry` deja al trabajo en `pending` con espera creciente (`RetryBackoff`: 15 s, 30 s, 1 min, 2 min, tope 5 min; o lo que pida el servidor, con el mismo tope) y el ciclo sigue con el próximo listo. **Sin máximo de intentos**: la espera nunca es abandono. Un reporte trabado no frena al siguiente; lo que depende de él espera |
| Falla de red | Es la única que corta el ciclo. El trabajo no espera: sale con el próximo disparo (red que vuelve, volver a la app). Por si la red no avisa (portal cautivo), el motor deja una prueba armada con la misma espera creciente |
| Un solo temporizador de reintento | Para lo que vence primero (la espera del trabajo más próximo o la prueba tras una falla de red); se rearma al terminar cada ciclo y se cancela con `dispose`. La espera vive en el almacén (`nextAttemptAt`): sobrevive a reiniciar la app |
| Orden y dependencias | Entre los listos sale primero el de menor `sequence`; un trabajo no sale antes de que estén `done` los que declaró en `dependsOn`, aunque el reloj del teléfono retroceda (T-15). Un `invalid` deja esperando solo a sus dependientes |
| Lo rechazado queda visible | `invalid` no se reintenta solo: `errorQueue()`, `requeue`, `requeueAllInvalid`, `discard` (arrastra a los dependientes) |
| Dueño por trabajo | Solo sale lo del usuario con sesión; si se cierra a mitad del ciclo, no sale más. Lo de otro usuario queda intacto: ni sale, ni se ve en `errorQueue()`, ni lo descarta o reencola otro (T-13) |
| Dos carriles, ciclo intercalado (T-15) | En cada vuelta sale primero lo listo del carril de **datos** y solo si no hay nada, **una** foto; después de la foto se vuelve a mirar los datos (esa foto pudo destrabar a otro trabajo, o pudo entrar algo). Un dato encolado durante una tanda de fotos sale antes que la foto siguiente. El carril es el del trabajo (`SyncJob.lane`), no el del tipo |
| Avisos de avance | Se publica al empezar, **después de cada trabajo** y al terminar (`SyncProgressPort`): trabajos pendientes e inválidos, `pendingBytes` (lo que pesan las fotos que faltan, según el `bytes` del payload: `SyncJob.payloadBytesKey`, menos lo ya enviado de la que sube) y `active` (qué se está enviando y su avance, a partir del `onProgress` del transporte). Solo el motor publica |
| Disparadores | `appStarted`, `appResumed`, `networkRestored`, `jobEnqueued` (con 2 s para agrupar), `sessionChanged`, `manual` y `retryTimer`. Además, el motor mismo despierta cuando `SessionPort.changes` trae un usuario con sesión (iniciar o cambiar de usuario); un cierre de sesión no dispara nada |
| Sin timer periódico | Solo despiertan los disparos del puerto, la espera del 429, los 2 s para agrupar lo encolado (`jobEnqueued`) y el temporizador de reintento (`retryTimer`) |

Reloj retrocedido: la espera de un trabajo que falló es una hora absoluta guardada en el almacén (`nextAttemptAt`). Al empezar cada ciclo el motor llama a `JobStore.clampWaits(now, atMost: retryBackoff.max)`, que acorta toda espera guardada que pase de `now + 5 min`; así, aunque el reloj retroceda días, ningún trabajo espera más que la espera máxima (y el temporizador de reintento tampoco). Un retroceso corto solo alarga la espera lo que retrocedió. El orden de salida no depende del reloj.

Con el subidor de fotos cableado, el transporte ya no hace falta que publique `active` por su cuenta: el motor lo hace con el `onProgress` que le pasa en cada envío. `UuidV7` genera ids ordenables por tiempo.

Tests (`test/engine/`): reinicio, 429, sesión, cola de error, ciclo de vida y concurrencia (portados de Colportores); los de #28: `reintento_por_trabajo_test` y `retry_backoff_test` (espera creciente, sin máximo, un temporizador), `dependencias_test` (T-15) y `duenio_test` (T-13); y los de #29: `carriles_test` (datos antes que fotos, T-15), `avance_test` (bytes por subir y transferencia en curso), `ciclo_unico_test` (T-12), `disparos_test` (incluye la sesión), `reloj_test` y `caos_test` (T-23).

### Caos con semilla (T-23)

`caos_test.dart` corre 120 semillas de 60 operaciones al azar cada una: encolar reportes (con las fotos antes o después), visitas y productos, de uno de dos usuarios; cortar y devolver la red; perder respuestas (el servidor aplicó y el teléfono no se enteró); rechazos, 503, 429 y 401; retroceder el reloj (hasta 20 min o varios días); cambiar de usuario; reintentar o descartar lo fallido; y **matar la app a mitad de un envío** y arrancarla de nuevo (el motor viejo muere de verdad: no envía ni se entera de nada más). Se comprueba en cada envío (el almacén lo tiene en vuelo, el dueño es el de la sesión, lo que espera ya está hecho en el servidor y en el almacén, no hay datos listos esperando a la foto, un solo envío a la vez) y al final, con todo arreglado (en reposo nada en vuelo, cada trabajo aplicado una vez, lo rechazado sigue inválido, nada hecho que el servidor no tenga ni aplicado que haya quedado pendiente, y la cola de cada usuario vacía salvo lo que espera a un rechazado). Si falla, el mensaje trae la semilla y la secuencia: `dart test test/engine/caos_test.dart -N "semilla 42"`.
