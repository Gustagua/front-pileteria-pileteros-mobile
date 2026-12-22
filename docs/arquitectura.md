# GPG Mobile - Arquitectura

## Patrón: Hybrid Clean Architecture

La app sigue una arquitectura por capas con dependencias hacia adentro, MVVM en la presentación (Provider + `ChangeNotifier`) y, para la subida de datos, un **motor de sincronización** propio en un paquete de Dart aparte (`packages/sync_engine`). La decisión de fondo sobre sincronización es el ADR-005 de `docs-organizacion`: **una sola cola persistente, que corre en el proceso principal con la app abierta**; no hay tareas de fondo del sistema.

## Principios

1. **Dependencias hacia abajo**: UI → ViewModel → casos de uso / repositorios → datos e infraestructura. Las capas internas no importan las externas.
2. **Dominio sin infraestructura**: `lib/domain` no depende de Hive ni de Supabase (la única excepción es `PhotoCaptureService`, que usa `image_picker` y `path_provider`).
3. **Idempotencia**: todo lo que sube lleva una clave generada en el teléfono (`client_local_id`, `visita_id` + tipo, `foto_id`, id del producto): repetir un envío no duplica nada (ADR-007).
4. **Nada se pierde ni se duplica**: lo que se crea sin red pasa por la cola y no se borra del teléfono hasta que el servidor confirma (ADR-005).
5. **Fuente de verdad**: Supabase es la verdad; Hive guarda la copia para trabajar sin red (catálogos, borradores) y la cola de envío.
6. **RF5**: los listados de reportes se leen siempre del servidor (no hay copia local).
7. **La RLS es la única barrera de permisos**: la app no decide permisos; ocultar un botón no es una regla de acceso.

---

## Estructura de carpetas

```
lib/
├── core/                    # service_locator.dart (DI manual), config, constantes, extensiones
│   └── di/hive_adapters.dart   # registro a mano de los adaptadores de Hive
├── domain/                  # Entidades, repositorios (interfaces), servicios de dominio, Result
│   ├── entities/            # Report, ReportPhoto, PhotoItem, CatalogSyncInfo...
│   ├── repositories/        # Interfaces: Auth, Catalog, Draft, Notification, Queue, Report, Sync, Visita
│   ├── services/            # TaskSchedulingService, PhotoCaptureService, PendingUploads, AppVersion...
│   └── core/                # Result, MissingPhotosFailure
├── application/             # Casos de uso (auth, catalog, report) y DTOs
│   └── usecases/            # p. ej. RequestSignOutUseCase (cierre de sesión con pendientes)
├── data/                    # Implementaciones de las interfaces del dominio
│   ├── datasources/         # local (Hive) y remoto (Supabase) de auth, catálogos, reportes, notificaciones
│   ├── repositories/        # ReportRepositoryImpl, JobQueueRepository, QueuedVisitaRepository, CatalogRepositoryImpl...
│   └── services/            # Borradores, exportadores, diagnóstico, envío de reportes
├── infra/                   # Infraestructura técnica, sin lógica de negocio
│   ├── storage/             # boxes, apertura segura (nunca borra), adaptadores Hive
│   ├── sync/                # TODO lo que sube y baja (ver abajo)
│   ├── auth/                # LUS (desbloqueo local), clasificador de errores de auth
│   ├── network/             # conectividad
│   ├── notifications/       # push (Firebase), notificaciones locales y en la app
│   ├── logging/             # PersistentLogger y CrashReportingLogger (el puerto es de gustagua_core)
│   ├── crash_reporting/     # Sentry
│   ├── edge_functions/      # cliente de Edge Functions
│   ├── bootstrap/           # AppInitializationService: orden de arranque
│   └── app_version/         # versión mínima obligatoria
└── presentation/            # features/<feature>/{viewmodels,views,widgets}
    └── features/            # auth, home, hotels, pools, reports, notifications, settings, sync, splash, app_update

packages/sync_engine/        # el motor de sincronización: Dart puro, sin Flutter ni la app
```

### Dentro de `lib/infra/sync/`

| Carpeta | Qué hay |
|---|---|
| `adapters/` | Puertos del motor implementados contra Supabase: transporte de datos (RPC), subidor de fotos, sesión, conectividad, clasificadores de fallas |
| `jobs/` | Quien encola cada cosa (`ReportJobEnqueuer`, `ProductJobEnqueuer`, `VisitaJobEnqueuer`), el reconciliador de borradores, la limpieza del ciclo |
| `store/` | `HiveJobStore`: la cola persistente |
| `runtime/` | `SyncRuntime`: arma el motor y lo conecta al ciclo de vida de la app |
| `catalog/` | La bajada de catálogos como tarea del ciclo |
| `foreground/`, `background_grace/` | Notificación de subida de Android y prórroga corta de iOS |
| `photo_cleanup/`, `photo_policy/`, `measurement/`, `pending_uploads/` | Limpieza de fotos, «solo Wi-Fi», medición y conteo de pendientes |

Los detalles de cada pieza están en los documentos de cada una (ver la tabla de [`README.md`](README.md)); la arquitectura del motor en [`queue-architecture.md`](queue-architecture.md).

---

## Capas y responsabilidades

### Domain
- **Entities**: objetos de negocio (`Report`, fotos, estado de catálogos). Los modelos de catálogo compartidos (`Cuenta`, `Piscina`, `Ingreso`, `Visita`...) vienen de `gustagua_core`.
- **Repositories** (interfaces): contratos que implementa Data.
- **Services**: lógica que no pertenece a una entidad (cuándo vence una tarea, captura de fotos, conteo de pendientes).
- **Result**: los casos de uso devuelven `Result`, no lanzan.

### Application
- **Casos de uso**: una operación por caso, orquestando interfaces. DTOs entre capas.

### Data
- **DataSources**: acceso directo a Hive y a Supabase.
- **Repositories**: implementan las interfaces del dominio. `ReportRepositoryImpl.submitReporte` **encola**; no sube. `QueuedVisitaRepository` encola y mantiene el caché de la visita abierta.

### Infra
- Adaptadores técnicos. **Sin lógica de negocio.** `lib/infra/sync/` es el pegamento entre la app y el motor.

### Presentation
- **ViewModels** (`ChangeNotifier`, vía Provider): estado y lógica de la vista. **Views**: widgets sin lógica de negocio. Un archivo de presentación no pasa de 600 líneas (lo comprueba un test, [`testing.md`](testing.md)); lo que crece se extrae a `<feature>/widgets/`.

### El motor (`packages/sync_engine`)
- Dart puro: no importa Flutter, Hive ni nada de la app (lo verifica `test/boundaries_test.dart`). Define el trabajo (`SyncJob`), los puertos (almacén, transporte, sesión, conectividad, progreso, disparadores, reloj) y el ciclo. Quien lo usa le inyecta los adaptadores. Se muda a `lib-core` cuando haya un segundo consumidor (ADR-005).

---

## Cómo viaja un dato hacia el servidor

```
 Vista ──► ViewModel ──► Repositorio (Impl) ──► Enqueuer ──► JobStore (Hive: sync_jobs_box)
                                                                    │  (el almacén avisa: jobEnqueued)
                                                                    ▼
   disparos: abrir, volver, red, sesión, «Sincronizar ahora»  ──►  SyncEngine (un ciclo a la vez)
                                                                    │
                                          JobTransport: RPC  /  subidor de fotos (sign-upload + PUT)
                                                                    ▼
                                                              Supabase (RLS)
```

Todo lo que sube (reportes, fotos, productos agregados, entradas y salidas de visitas) pasa por esta cola. Lo que baja (catálogos) corre como tarea del mismo ciclo. La pantalla «Sincronización» y los indicadores leen el progreso del motor, no el almacén.

---

## Contratos fundamentales

| Contrato | Responsabilidad |
|---|---|
| `ReportRepository` / `ReportRepositoryImpl` | Enviar (encolar) reportes, agregar productos a un reporte enviado, leer reportes del servidor |
| `DraftRepository` | Borradores del reporte (con dueño) |
| `QueueRepository` / `JobQueueRepository` | Estado de lo pendiente de envío, armado sobre los trabajos del motor |
| `VisitaRepository` / `QueuedVisitaRepository` | Entrada y salida de un hotel |
| `CatalogRepository` | Copia local de catálogos y su bajada con el cursor del servidor |
| `AuthRepository` | Sesión de Supabase Auth |
| `JobStore`, `JobTransport`, `SessionPort`, `ConnectivityPort`, `SyncProgressPort`, `SyncTriggerPort`, `SyncClock` (motor) | Puertos del motor; implementaciones reales en `lib/infra/sync/adapters/` y `store/` |
| `LoggerPort` (de `gustagua_core`) | Logs estructurados (ver [`observabilidad.md`](observabilidad.md)) |

> La autenticación es solo Supabase Auth: no hay registro de dispositivos ni firmas (`DeviceIdentityPort` y `SignaturePort` se eliminaron), y **tampoco hay «worker tokens»** para un proceso de fondo: la sesión la renueva solo el SDK.

---

## Reglas de arquitectura

### Permitido
- La UI llama a ViewModels; los ViewModels, a casos de uso y repositorios del dominio.
- Los repositorios implementan interfaces del dominio y encolan por `sl.syncRuntime!.jobStore` (el almacén que despierta al motor).

### Prohibido
- La UI accede directamente a datasources.
- El dominio importa Hive o Supabase.
- Encolar por el almacén «de adentro» (solo el que avisa despierta al motor) o crear una tarea de fondo: la cola corre en el proceso principal.
- Subir con una vía propia (una llamada directa al servidor «por esta vez»): un tipo de dato nuevo es un tipo de trabajo del motor ([`queue-architecture.md`](queue-architecture.md)).
- `print` en producción, un `Future` suelto en una función `async`, un `catch` vacío sin comentario (el análisis y un test de estructura lo cortan).

### Validación
`bin/check.sh` (en CI de PR): análisis estático con warnings fatales, todos los tests, y el análisis y los tests del paquete del motor. Ver [`testing.md`](testing.md) y [`lint-baseline.md`](lint-baseline.md). No hay (todavía) scripts que verifiquen las capas ni una cobertura mínima.
