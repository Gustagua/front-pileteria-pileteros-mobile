# sync_engine

Motor de sincronización del mobile de pileteros: **modelo de trabajo, puertos, suite de contrato del almacén y dobles en memoria**. Esta primera entrega no trae comportamiento del motor (el ciclo, los reintentos y los carriles llegan en los issues siguientes del Ola S2); fija los contratos para que el almacén, el transporte, la sesión, el subidor y la pantalla se programen en paralelo.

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
  runJobStoreContract('hive', () async => HiveJobStore(...), reopen: ...);
}
```

La corren el doble en memoria y el `HiveJobStore`. Con `reopen` prueba además que todo (secuencia incluida) sobrevive a reabrir.

Reglas que fija: encolar es idempotente por id y en lotes atómicos; las dependencias tienen que existir al encolar; `claimReady` entrega por secuencia solo lo del dueño, con dependencias hechas y espera vencida; los `sin sesión` y `429` no suman intentos; descartar arrastra a los dependientes; lo hecho no se purga mientras otro lo espere.

Si #28 o #29 cambian el modelo o un contrato, actualizan también los adaptadores ya mergeados.
