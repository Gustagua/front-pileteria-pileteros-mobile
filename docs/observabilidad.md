# GPG Mobile - Observabilidad

Qué deja la app para saber qué le pasa en el teléfono de un piletero: logs, reporte de errores (Sentry), medición de la sincronización y lo que ve el propio piletero. Describe lo que **existe**; las metas de rendimiento están en [`requisitos.md`](requisitos.md).

> Hay **un solo mecanismo de métricas**: la medición de la sincronización (sección 9), que sale por Sentry. **No hay** una librería de métricas general (`MetricsPort`, contadores, histogramas), ni alertas automáticas, ni *feature flags* de degradación, ni scripts de validación de cobertura o de capas en CI: estaban en una versión anterior de este documento como diseño y no se construyeron. Las metas (arranque p95 < 3 s, etc.) son objetivos que hoy no se miden de forma automática.

---

## 1. Logging

### `LoggerPort`

El puerto, `ConsoleLogger` y `NullLogger` vienen de `gustagua_core` (`lib-core`, `lib/src/logging/`): la app no tiene copias propias. En `lib/infra/logging/` quedan solo `PersistentLogger`, `CrashReportingLogger` y `LogEntry`. La app nunca usa `print` (el análisis lo corta, ver [`lint-baseline.md`](lint-baseline.md)).

```dart
abstract interface class LoggerPort {
  void debug(String message, {Map<String, dynamic>? ctx});
  void info(String message, {Map<String, dynamic>? ctx});
  void warn(String message, {Map<String, dynamic>? ctx});
  void error(String message, {Object? exception, StackTrace? stackTrace, Map<String, dynamic>? ctx});
}
```

Cómo se arma en `ServiceLocator`: `ConsoleLogger` (consola) envuelto por `PersistentLogger` (guarda cada entrada en el box `worker_logs_box`, un `LogEntry`, hasta 500: purga las más viejas) y por `CrashReportingLogger` (cada `error` sale también a Sentry, sección 8). `NullLogger` es el logger vacío para tests.

### Niveles

| Nivel | Uso |
|---|---|
| `debug` | Desarrollo, detalles técnicos |
| `info` | Operaciones normales (`report_enqueued`, `visit_entry_enqueued`) |
| `warn` | Recuperable o inesperado (`box_quarantined`, `job_store_unreadable`, `photo_sweep_blocked`) |
| `error` | Requiere atención; sale a Sentry |

### Contexto estructurado

Cada log lleva un `ctx` con una clave `event` estable (`report_enqueued`, `sync_request_failed`, `catalog_download_cycle_failed`, `photo_sweep_done`, `report_housekeeping_failed`...) y los ids que ayudan a seguirlo. Nada de interpolar datos en el mensaje, y nada de datos del cliente o del piletero en el contexto de un `error` (ver sección 8).

---

## 2. Lo que ve el piletero (y soporte)

La sincronización es observable desde la propia app, sin herramientas:

- **Pantalla «Sincronización»** ([`pantalla-sincronizacion.md`](pantalla-sincronizacion.md)): qué falta subir, cuánto, por qué está trabado y qué se puede hacer; indicador en Home. Es la primera herramienta de diagnóstico.
- **«Exportar»** (en esa pantalla): arma un ZIP con lo de un reporte (datos, fotos y log) o con los trabajos de una visita (tipo, estado, intentos, código del error y datos que viajan; nunca claves ni sesión) para mandárselo a soporte (`FailedReportExporter`, `SyncJobExporter`). Lo acompaña un snapshot de diagnóstico (`DiagnosticsCollector`: versión de la app, dispositivo, estado de la sesión del SDK y estadísticas de la cola).
- **Notificación de subida** en Android y aviso «quedan N fotos» en iOS ([`servicio-primer-plano-android.md`](servicio-primer-plano-android.md), [`prorroga-ios.md`](prorroga-ios.md)).

---

## 3. Runbook (la cola no sale)

1. **Mirar «Sincronización»**: ¿hay trabajos `inválidos`? Cada uno trae su motivo (por código, nunca el texto del servidor) y «Reintentar» / «Descartar» / «Exportar». Un reporte `inválido` frena a sus fotos; una foto inválida no frena al reporte.
2. **¿Espera?** Un trabajo que falló por red o por el servidor reintenta solo con espera creciente (15 s a 5 min), **sin límite de intentos**: no se «agota». «Sincronizar ahora» ignora la espera de un trabajo, no el freno global de un 429.
3. **¿Sin sesión?** El motor se detiene hasta que haya sesión («Iniciá sesión para terminar de enviar»). Nada sale a nombre de otro usuario.
4. **¿Solo Wi-Fi?** Con «Subir fotos solo con Wi-Fi» las fotos esperan a que haya Wi-Fi y no salen por datos móviles ([`fotos-solo-wifi.md`](fotos-solo-wifi.md)).
5. **¿La app está cerrada?** Si el piletero no vuelve a abrir la app, lo pendiente no sale: no hay tarea de fondo (ADR-005). iOS da solo una prórroga corta al salir.
6. **¿El almacén se apartó?** Si Home mostró «No pudimos leer lo pendiente de envío», el archivo original quedó al lado (`sync_jobs_box.hive.corrupto-<fecha>`) y los reportes se vuelven a preparar desde los borradores ([`cambio-de-via-reportes.md`](cambio-de-via-reportes.md), [`almacen-hive.md`](almacen-hive.md)).
7. **Foto lenta**: las fotos suben a calidad plena y sin tope de tamaño (ADR-006); si el problema es el ancho de banda, esperar a una red mejor: el motor reintenta solo. El `PUT` corta si no avanza ningún byte en 30 s y vuelve a intentar.
8. **Del lado del servidor**: los logs de las Edge Functions (`sign-upload`, etc.) y `backend-supabase:docs/observabilidad.md`.
9. **Sin cerrar sesión**: con reportes, fotos, productos o visitas sin enviar no se puede cerrar sesión ([`cierre-de-sesion.md`](cierre-de-sesion.md)).

---

## 4. Catálogos

La bajada de catálogos no tiene métricas propias: un fallo sale como `warn`/`error` con su `event` (`catalog_download_cycle_failed`) y se reintenta con el próximo disparo ([`bajada-de-catalogos.md`](bajada-de-catalogos.md)). «Forzar resincronización» en Configuración dice cómo salió.

---

## 5. Métricas generales, alertas y feature flags: no hay

Una versión anterior de este documento listaba métricas (`report_queue_length`, `catalog_delta_apply_ms`, `edge_invocation_total`...), un `MetricsPort`, reglas de alerta, *feature flags* de degradación (`FeatureFlags`, `ENABLE_REPORT_UPLOAD_WORKER`...) y un runbook de «deltas lentos» por Realtime. **Nada de eso existe en el código.** Lo que sí mide la app es la sincronización (sección 9); el resto se diagnostica con la pantalla «Sincronización», los logs y Sentry.

## 6. Metas de rendimiento

Arranque en frío p95 < 3 s, tema estable < 1,5 s y las demás metas de [`requisitos.md`](requisitos.md) son **objetivos**: no hay instrumentación que las mida de forma automática. Se verifican a mano en un dispositivo de gama media antes de publicar (ver las pruebas pendientes en [`cambio-de-via-reportes.md`](cambio-de-via-reportes.md)).

## 7. Validaciones en CI

`bin/check.sh` (análisis estático con warnings fatales, todos los tests y el paquete del motor) es la única validación automática; no hay scripts de capas, de cantidad de `print` ni de cobertura mínima: ver [`testing.md`](testing.md) y [`lint-baseline.md`](lint-baseline.md).

## 8. Reporte de errores y caídas (Sentry, G-19)

**Decisión de Cristian (18/12/2026):** Sentry para mobile y web, un solo centro de información de errores (reemplaza la elección anterior de Crashlytics). Las alertas de las Edge Functions y de los cron van al mismo Sentry (issues de backend).

### Qué hace la app

- `lib/infra/crash_reporting/`: puerto `CrashReporter` (el resto de la app no conoce Sentry), `SentryCrashReporter` (SDK `sentry_flutter`), `CrashReportingConfig` (DSN y entorno) y `CrashScrubber` (limpieza de datos personales).
- `lib/infra/logging/crash_reporting_logger.dart`: decorador de `LoggerPort`. **Cada `logger.error(...)` sale a Sentry**, con su contexto estructurado (`ctx`). Los demás niveles solo se delegan. Se arma en `ServiceLocator` envolviendo al `PersistentLogger`.
- Errores no capturados de Flutter (`FlutterError.onError`), de la zona y de `PlatformDispatcher.onError`, y caídas nativas (Android e iOS): los engancha el SDK en `main()`.
- Cada evento lleva **entorno** (`local`/`staging`/`production`, el de `GUSTAGUA_ENV`), **versión de la app** (`gpg@x.y.z+build`, la arma el SDK desde el paquete instalado) y **sistema operativo y modelo**.
- **Usuario**: solo el ID real de la cuenta (`identifyUser` al ingresar o abrir con sesión; `clearUser` al cerrar sesión).

### Qué datos salen (Decisión de Cristian, 18/12/2026)

Sale: ID de usuario, versión de la app y del sistema, entorno, el error, su traza y el contexto del log. **No sale**: correo, nombre ni ubicación. Lo asegura `CrashScrubber` en `beforeSend` y `beforeBreadcrumb`:

- el usuario del evento se reduce al ID (se descartan correo, nombre, IP y geolocalización);
- las claves del contexto que parecen correo, nombre, teléfono, dirección, ubicación, coordenadas, token o contraseña pierden su valor (`<redacted>`);
- en mensajes y excepciones, los correos, JWT y `Bearer …` se reemplazan por `<email>`, `<jwt>` y `Bearer <token>`;
- `sendDefaultPii = false`, sin capturas de pantalla ni jerarquía de vistas, sin breadcrumbs de toques en la UI (traen el texto de los botones) y sin trazas de rendimiento.

Regla para quien escribe un `logger.error`: no armes el mensaje con datos del cliente o del piletero; ponelos en `ctx` con una clave neutra (`report_id`, no `nombre`).

### DSN y entornos

- El DSN va solo por `--dart-define=SENTRY_DSN=...` (Codemagic: variable `SENTRY_DSN` del grupo `Supabase`, opcional). **Nunca** en el repo, un issue ni un comentario.
- **Sin DSN la app no reporta y no falla** (`NoopCrashReporter`). Si el SDK falla al iniciar, la app se abre igual.
- **Un proyecto de Sentry propio del mobile**, en la misma organización que el de la web (Decisión del orquestador, por el mapa de decisiones, 21/12/2026: Sentry en sentry.io gratis y un proyecto por app). Crear el proyecto y cargar `SENTRY_DSN` como variable secreta de Codemagic lo hace Cristian (o un agente con Chrome con su OK).
- **Símbolos de depuración**: los workflows de release de Codemagic suben los dSYM de iOS y el `mapping.txt` de Android con `@sentry/cli`, igual que la web sube sus source maps. Usan un token propio de permiso mínimo (`SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, variables secretas); sin ellos se salta la subida, y si falla avisa sin tirar el release. Límite conocido: Sentry asocia el `mapping.txt` a la app por un UUID que hoy no se inyecta en el manifiesto (hace falta el plugin de Gradle de Sentry); los errores de Dart no se ofuscan, así que no lo necesitan.
- Hay un solo proceso: la cola corre en el proceso principal con la app abierta (no hay otro isolate ni tarea de fondo que reportar).

### Cómo probarlo (un error forzado)

```bash
flutter run -t lib/dev/crash_reporting_probe.dart \
  --dart-define=SENTRY_DSN=<dsn del proyecto> --dart-define=GUSTAGUA_ENV=staging
```

La pantalla tiene tres botones: error logueado por `LoggerPort.error`, error no capturado y caída nativa. En el panel de Sentry el evento tiene que mostrar el entorno, la versión de la app y el usuario `probe-crash-reporting`, sin correo, nombre ni IP.

## 9. Medición de la sincronización (SYNC-34, mobile#41)

Anota, **sin datos personales**, lo que hace falta para decidir dos cosas del informe de sincronización (§5.6 y §8.5): si hace falta la subida por partes de las fotos y si vale la pena la fase 2 de iOS (seguir subiendo fuera de la app). Corre sobre Sentry (G-19): son eventos de nivel `info` con el mensaje `Medición: <nombre>` y la etiqueta `medicion`; el dato está en el contexto `medicion` del evento. Sin DSN no se mide ni se junta nada.

### Qué se mide

| Evento (`medicion`) | Cuándo sale | Qué lleva |
|---|---|---|
| `sync_fotos_subidas` | Al cerrar un ciclo del motor, al salir de la app o al juntar 20 fotos | `cantidad`, `bytes_maximo`, `segundos_maximo` y `fotos`: una muestra por foto con `bytes` (lo que pesa), `captura_a_confirmacion_s` (desde que se sacó hasta que el servidor la confirmó), `encolado_a_confirmacion_s` e `intentos` |
| `sync_trabajos_invalidos` | Igual que el anterior | `cantidad` y `trabajos`: por cada trabajo que el servidor dejó inválido, `tipo`, `codigo` del error (nunca su mensaje), `intentos`, `edad_s` y `bytes` si es una foto |
| `sync_estado_de_la_cola` | Al abrir la app, al volver a primer plano, al salir y al cerrar un ciclo; **como mucho una vez por hora**, y solo si hay algo pendiente o inválido | `pendientes`, `invalidos`, `fotos_pendientes`, `bytes_pendientes`, `mas_antiguo_s`, `mas_antiguo_tipo`, `mas_antiguo_intentos`, `mas_antiguo_supera_24h` e `invalido_mas_antiguo_s` |

- **«Captura»** es la hora que lleva en su nombre el archivo que guarda `PhotoCaptureService` (`<borrador>_<microsegundos>_<n>.<ext>`); el motor la guarda en el trabajo de la foto (`capturadaEn`, en UTC) al encolar el reporte. Si el nombre no la trae (una foto vieja), la muestra no lleva `captura_a_confirmacion_s` y se mide solo desde el encolado. Los tiempos no bajan de cero si el reloj del teléfono retrocede.
- **«Confirmación»** es el momento en que el trabajo de la foto pasa a `done` (el servidor la confirmó). Una foto que el piletero eligió enviar sin ella (`descartar`) no se mide: no hay nada que subir.
- **Qué no sale nunca**: rutas ni nombres de archivo, ids de reportes, de fotos o de trabajos, el mensaje de un error (puede nombrar datos del cliente) ni nada del contenido del reporte. El ID de la cuenta lo agrega el reporter, igual que en los errores, y los datos pasan por `CrashScrubber`.
- **Agrupado a propósito**: las muestras se juntan en memoria y salen en pocos eventos para no gastar el cupo de eventos de Sentry (un evento por foto lo agotaría). Si la app se cierra de golpe antes de que salgan, esas muestras se pierden: es una medición, no un registro de lo enviado. Cada evento también queda en el log local (`PersistentLogger`).

### Cómo se usa para decidir

- **Subida por partes** (informe §5.6): mirar `bytes_maximo` y la distribución de `bytes` en `fotos`. El umbral orientativo del informe es de unos 15 MB: si una parte importante lo supera, o `captura_a_confirmacion_s` / `encolado_a_confirmacion_s` llegan a minutos con mala señal, se agrega la subida por partes detrás de la misma interfaz. Decide Cristian con los datos.
- **iOS fase 2** (SYNC-44): mirar `captura_a_confirmacion_s` y `mas_antiguo_s` / `mas_antiguo_supera_24h`: si lo que se saca queda esperando horas porque el piletero cierra la app, la subida fuera de la app tiene sentido.
- **Trabajos inválidos**: `sync_trabajos_invalidos` agrupa por `codigo`; un código que se repite es un problema de contrato o de dato, no del teléfono.

### Dónde está en el código

- `lib/infra/sync/measurement/`: `SyncMeasurementRecorder` (junta y manda), `MeasuringJobStore` (envoltorio del almacén: ve cada `markDone` y `markInvalid`) y `SyncMeasurementTask` (tarea del ciclo: saca lo juntado y mira la cola). Se arman en `ServiceLocator._startSyncRuntime`; `SyncRuntime(measurement:)` solo le avisa cuándo mirar la cola.
- `CrashReporter.captureMeasurement` es el puerto; `SentryCrashReporter` lo manda como mensaje `info` con el contexto `medicion`.
- Medir **nunca** cambia ni demora la subida: ninguno de los métodos lanza y, sin reporter activo, no hacen nada.
