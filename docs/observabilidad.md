# GPG Mobile - Observabilidad

Métricas, logging y monitoreo para GPG Mobile.

---

## 1. Métricas Clave

### Startup

| Métrica | Descripción | Umbral p95 |
|---------|-------------|------------|
| `startup_cold_start_ms` | Tiempo desde launch hasta UI interactiva | < 3000ms |
| `startup_catalog_load_ms` | Tiempo cargar catálogos desde Hive | < 1000ms |

### Delta Sync

| Métrica | Descripción | Umbral p95 |
|---------|-------------|------------|
| `delta_events_received_total` | Eventos recibidos por Realtime | - |
| `catalog_delta_apply_ms` | Latencia aplicar un delta | < 2000ms |
| `delta_queue_lag_ms` | Lag de la cola de eventos | < 5000ms |
| `fallback_runs_total` | Ejecuciones de fallback sync | - |
| `catalog_gap_detected_total` | Gaps de versión detectados | Alerta > 5/día |

### Pipeline de Reportes

| Métrica | Descripción | Umbral p95 |
|---------|-------------|------------|
| `report_enqueue_total` | Reportes encolados | - |
| `report_queue_length` | Tamaño actual de cola | Alerta > 10 |
| `report_upload_latency_ms` | Latencia total (imágenes + submit) | < 120000ms |
| `report_submit_duration_ms` | Latencia solo submit | < 5000ms |
| `report_upload_retry_total{reason}` | Reintentos por motivo | - |
| `draft_to_submit_latency_ms` | Tiempo finalizar → submit OK | - |
| `draft_validation_failure_total` | Drafts que fallan validación | - |

### Sesión y Auth

| Métrica | Descripción | Umbral p95 |
|---------|-------------|------------|
| `session_refresh_total{result}` | Intentos de refresh (success/failure) | - |
| `auth_token_refresh_ms` | Latencia refresh de token JWT | < 2000ms |

### Tema Adaptativo

| Métrica | Descripción | Umbral |
|---------|-------------|--------|
| `theme_first_stable_ms` | Tiempo hasta tema estable | p95 < 1500ms |
| `theme_stabilization_emissions` | Emisiones hasta estable | ≤ 2 |
| `theme_auto_changes_total` | Cambios automáticos de tema | - |

### Edge Functions

| Métrica | Descripción | Umbral p95 |
|---------|-------------|------------|
| `edge_invocation_total{function}` | Invocaciones por función | - |
| `edge_invocation_latency_ms{function}` | Latencia por función | < 5000ms |
| `edge_invocation_error_total{function,error}` | Errores por función | - |

---

## 2. Logging

### LoggerPort Abstraction

```dart
abstract class LoggerPort {
  void debug(String message, {Map<String, dynamic>? ctx});
  void info(String message, {Map<String, dynamic>? ctx});
  void warn(String message, {Map<String, dynamic>? ctx, Object? error});
  void error(String message, {Map<String, dynamic>? ctx, Object? error, StackTrace? stack});
}

// Implementación
class AppLogger implements LoggerPort {
  @override
  void info(String message, {Map<String, dynamic>? ctx}) {
    final logEntry = LogEntry(
      level: LogLevel.info,
      message: message,
      context: ctx,
      timestamp: DateTime.now(),
    );
    _sink.write(logEntry);
  }
}
```

### Niveles

| Nivel | Uso | Ejemplo |
|-------|-----|---------|
| `debug` | Desarrollo, detalles técnicos | `logger.debug('Delta applied', ctx: {'ver': 123})` |
| `info` | Operaciones normales | `logger.info('Report submitted', ctx: {'id': 'abc'})` |
| `warn` | Situaciones inesperadas recuperables | `logger.warn('Retry scheduled', ctx: {'attempt': 3})` |
| `error` | Errores que requieren atención | `logger.error('Submit failed', error: e, stack: st)` |

### Contexto Estructurado

```dart
// ✅ Correcto: contexto estructurado
logger.info('Report submitted', ctx: {
  'event': 'submit_success',
  'local_id': report.localId,
  'server_id': result.serverId,
  'duration_ms': stopwatch.elapsedMilliseconds,
  'retry_count': retryCount,
});

// ❌ Incorrecto: string interpolation
logger.info('Report ${report.localId} submitted in ${duration}ms');

// ❌ Prohibido en producción
print('debug: $report');
```

---

## 3. Instrumentación

### MetricsPort

```dart
abstract class MetricsPort {
  void increment(String name, {Map<String, String>? tags});
  void gauge(String name, double value, {Map<String, String>? tags});
  void histogram(String name, double value, {Map<String, String>? tags});
  void timing(String name, Duration duration, {Map<String, String>? tags});
}

// Uso en Use Cases
class ProcessUploadQueueUseCase {
  Future<void> execute() async {
    final stopwatch = Stopwatch()..start();
    
    try {
      await _processQueue();
      metrics.increment('report_submit_total', tags: {'result': 'success'});
    } catch (e) {
      metrics.increment('report_submit_total', tags: {'result': 'failure'});
      rethrow;
    } finally {
      metrics.timing('report_submit_duration_ms', stopwatch.elapsed);
    }
  }
}
```

---

## 4. Alertas

### Reglas de Alerta

| Condición | Severidad | Acción |
|-----------|-----------|--------|
| `report_queue_length > 10` | Warning | Verificar conectividad |
| `catalog_gap_detected_total > 5/día` | Warning | Revisar Realtime |
| `startup_cold_start_ms p95 > 3500ms` | Warning | Optimizar startup |
| `report_upload_latency_ms p95 > 150000ms` | Critical | Revisar red/servidor |
| `edge_invocation_error_total > 10/hora` | Critical | Revisar Edge Functions |

---

## 5. Runbook

### Cola de Reportes Atascada

**Síntomas**: `report_queue_length` alto, reportes no se envían.

**Diagnóstico**:
1. Verificar `report_queue_length` y `delta_queue_lag_ms`
2. Revisar conectividad del dispositivo
3. Verificar estado de sesión (`session_refresh_total`)
4. Revisar logs de Edge Function

**Mitigación**:
1. Verificar que `ENABLE_HIVE_QUEUE=true`
2. Confirmar que worker está habilitado (`ENABLE_REPORT_UPLOAD_WORKER=true`)
3. Forzar retry manual si existe herramienta
4. Revisar `REPORT_UPLOAD_WORKER_INTERVAL_MIN` (default: 30 min)

### Deltas Lentos

**Síntomas**: `catalog_delta_apply_ms` alto, UI desactualizada.

**Diagnóstico**:
1. Verificar `catalog_delta_apply_ms` y `delta_events_received_total`
2. Revisar índices en tablas afectadas
3. Verificar tamaño de batch

**Mitigación**:
1. Reiniciar suscriptor Realtime si hay desincronización
2. Verificar stale-guard: `applyDelta` acepta `updated_at >= existente`
3. Forzar fallback sync manual

### Latencia Alta en Imágenes

**Síntomas**: `report_upload_latency_ms` alto.

**Diagnóstico**:
1. Verificar tamaño de imágenes (las fotos suben a calidad plena y sin tope de tamaño, ADR-006 y ADR-009)
2. Revisar ancho de banda
3. Verificar SignedUpload funcional

**Mitigación**:
1. No recomprimir ni bajar la calidad en el teléfono (política de calidad plena); si el ancho de banda es el problema, esperar a una red mejor: la cola reintenta sola
2. Verificar bucket de Cloudflare R2

### Problemas de Autenticación

**Síntomas**: `auth_token_refresh_ms` alto, errores `AuthFailure`.

**Diagnóstico**:
1. Verificar expiración de tokens
2. Revisar `session_refresh_total{result}`

**Mitigación**:
1. Forzar refresh de sesión
2. Verificar configuración de Auth en Supabase

---

## 6. Feature Flags de Degradación

```dart
class FeatureFlags {
  // Desactivar preload de imágenes
  static bool enableImagePreload = true;
  
  // Reducir frecuencia de sync de catálogos
  static Duration catalogSyncInterval = Duration(hours: 6);
  
  // Aumentar backoff de retries
  static Duration maxRetryDelay = Duration(minutes: 15);
  
  // Modo ahorro de datos
  static bool dataSaverMode = false;
  
  // Deshabilitar Realtime (solo fallback)
  static bool enableRealtime = true;
}
```

### Activación en Emergencia

```dart
// En respuesta a incidente
FeatureFlags.enableImagePreload = false;
FeatureFlags.catalogSyncInterval = Duration(hours: 12);
FeatureFlags.maxRetryDelay = Duration(minutes: 30);
```

---

## 7. Scripts de Validación CI

### static_arch_scan.dart
Detecta violaciones de capas (UI accediendo a repos directamente).

### count_prints.dart
Detecta `print()` en código de producción.

### coverage_gate.dart
Verifica cobertura mínima Domain+Data ≥ 40%.

```bash
# Ejecutar validaciones
dart run tools/static_arch_scan.dart
dart run tools/count_prints.dart
dart run tools/coverage_gate.dart --threshold=40
```

---

## 8. Reporte de errores y caídas (Sentry, G-19)

**Decisión de Cristian (18/12/2026):** Sentry para mobile y web, un solo centro de información de errores (reemplaza la elección anterior de Crashlytics). Las alertas de las Edge Functions y de los cron van al mismo Sentry (issues de backend).

### Qué hace la app

- `lib/infra/crash_reporting/`: puerto `CrashReporter` (el resto de la app no conoce Sentry), `SentryCrashReporter` (SDK `sentry_flutter`), `CrashReportingConfig` (DSN y entorno) y `CrashScrubber` (limpieza de datos personales).
- `lib/infra/logging/crash_reporting_logger.dart`: decorador de `LoggerPort`. **Cada `logger.error(...)` sale a Sentry**, con su contexto estructurado (`ctx`). Los demás niveles solo se delegan. Se arma en `ServiceLocator` envolviendo al `PersistentLogger`. (`logging/logger.dart`, con `DevelopmentLogger`, no lo usa nadie: el puerto vivo es `logger_port.dart`.)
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
- No cubre el isolate de Workmanager (`WorkerLogger`): la cola corre en el proceso principal con la app abierta.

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
