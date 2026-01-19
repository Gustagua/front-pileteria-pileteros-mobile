# GPG Mobile - Arquitectura

## Patrón: Hybrid Clean Architecture + Event-Driven

GPG sigue una arquitectura por capas con flujo unidireccional de dependencias y comunicación event-driven para sincronización.

## Principios

1. **Dependencias hacia abajo** - UI → Application → Domain ← Data/Infra
2. **Domain puro** - Sin dependencias de Flutter, Supabase, Hive
3. **Idempotencia** - Todas las operaciones de sync son idempotentes
4. **Event-driven** - Catálogos se sincronizan por eventos, no polling
5. **Single source of truth** - Hive para offline, Supabase para online
6. **RF5** - Listados de reportes siempre remotos (no cache persistente)

---

## Estructura de Carpetas

```
lib/
├── core/                    # Config, constants, extensions
│   ├── config/
│   ├── constants/
│   └── extensions/
│
├── domain/                  # Business logic (PURO DART)
│   ├── entities/            # Report, Pool, Account, Task...
│   ├── value_objects/       # PHValue, ChlorineValue, ReportFilters
│   ├── ports/               # Interfaces (repositories, services)
│   ├── services/            # Domain services (CatalogDeltaService)
│   └── events/              # Domain events (CatalogChanged, ReportEnqueued)
│
├── application/             # Use Cases (orquestación)
│   ├── usecases/            # CreateReportUseCase, SyncCatalogUseCase...
│   ├── facades/             # Fachadas opcionales para agrupar UC
│   ├── dtos/                # Data Transfer Objects
│   └── assemblers/          # ReportDetailAssembler (resolver catálogos)
│
├── data/                    # Implementaciones
│   ├── datasources/
│   │   ├── local/           # Hive adapters
│   │   └── remote/          # Supabase adapters
│   ├── repositories/        # Implementaciones de ports
│   └── mappers/             # Entity ↔ DTO conversión
│
├── infra/                   # Infraestructura técnica
│   ├── storage/             # Hive boxes management
│   ├── realtime/            # Supabase Realtime adapters
│   ├── scheduling/          # WorkManager adapters
│   ├── logging/             # LoggerPort implementations
│   └── notifications/       # Push/local notifications
│
├── presentation/            # UI Layer
│   └── features/
│       ├── auth/
│       │   ├── viewmodels/
│       │   └── views/
│       ├── report/
│       │   ├── viewmodels/  # ReportFormViewModel, ReportListViewModel
│       │   └── views/       # ReportFormView, ReportListView
│       ├── catalog/
│       ├── sync/
│       └── settings/
│
└── background/              # Workers (sin lógica de negocio)
    └── workers/
        ├── report_upload_worker.dart
        ├── catalog_sync_worker.dart
        └── drafts_cleanup_worker.dart
```

---

## Capas y Responsabilidades

### Domain
- **Entities**: Objetos de negocio con identidad (`Report`, `Pool`, `Account`, `Task`)
- **Value Objects**: Objetos inmutables con validación (`PHValue`, `ChlorineValue`)
- **Ports**: Interfaces que definen contratos (no implementaciones)
- **Services**: Lógica de dominio que no pertenece a una entidad
- **Events**: Eventos de dominio para comunicación desacoplada

### Application
- **Use Cases**: Orquestación de puertos, una operación por caso de uso
- **DTOs**: Objetos para transferir datos entre capas
- **Assemblers**: Ensamblan entidades complejas (ej: detalle con catálogos)

### Data
- **DataSources**: Acceso directo a Hive/Supabase
- **Repositories**: Implementan ports de Domain
- **Mappers**: Convierten DTOs ↔ Entities

### Infra
- **Adapters técnicos**: Crypto, scheduling, logging, realtime
- **Event Bus**: Comunicación entre componentes
- **No contiene lógica de negocio**

### Presentation
- **ViewModels**: Estado y lógica de presentación (Provider/Riverpod)
- **Views**: Widgets puros, sin lógica de negocio
- **Features**: Agrupación por funcionalidad

### Background
- **Workers**: Invocan Use Cases, sin lógica propia
- **Ejecutan en background** vía WorkManager

---

## Contratos (Ports) Fundamentales

| Puerto | Responsabilidad | Eventos |
|--------|-----------------|---------|
| `ReportDraftRepository` | CRUD drafts cifrados | - |
| `ReportUploadQueuePort` | Encolar/procesar reportes | `ReportEnqueued` |
| `ReportRemotePort` | Fetch summaries/detail, mark reviewed | - |
| `ReportSubmitPort` | Enviar reporte a Supabase | `ReportSubmitted` |
| `ImageUploadPort` | Subir imágenes a R2 con reintentos | `ImagesUploaded` |
| `CatalogRepository` | Cache local + delta sync | `CatalogChanged` |
| `TaskRepository` | Tareas de mantenimiento + frecuencias | `TaskConfigChanged` |
| `RetryPolicyPort` | Decidir backoff y clasificar errores | - |
| `SessionPort` | Estado de sesión Supabase Auth | `SessionStateChanged` |
| `LightLevelPort` | Sensor de luz ambiental | - |
| `ThemeSelectionPort` | Selección de tema adaptativo | - |

> **Nota**: Se eliminaron `DeviceIdentityPort` y `SignaturePort`. La autenticación se maneja completamente con Supabase Auth, sin necesidad de registro de dispositivos ni firmas Ed25519.

---

## Flujo de Datos

```
┌─────────────────────────────────────────────────────────────────┐
│                         PRESENTATION                             │
│                                                                  │
│   View ──► ViewModel ──► UseCase                                │
│     ▲                       │                                    │
│     │                       ▼                                    │
│     └────── State ◄──── Result                                  │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────────┐
│                         APPLICATION                              │
│                                                                  │
│   UseCase ──► Port (interface)                                  │
│                    │                                             │
└────────────────────┼─────────────────────────────────────────────┘
                     │
                     ▼
┌─────────────────────────────────────────────────────────────────┐
│                           DATA                                   │
│                                                                  │
│   RepositoryImpl ──► DataSource ──► Hive / Supabase            │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

---

## Reglas de Arquitectura

### ✅ Permitido
- UI llama a ViewModels
- ViewModels llaman a UseCases
- UseCases usan Ports (interfaces)
- Repositories implementan Ports
- Workers llaman a UseCases

### ❌ Prohibido
- UI accede directamente a repositorios
- Domain importa Flutter/Hive/Supabase
- UseCases acceden directamente a DataSources
- Widgets contienen lógica de negocio
- Workers contienen lógica de negocio

### Validación
Scripts de CI verifican estas reglas:
- `static_arch_scan.dart` - Detecta violaciones de capas
- `count_prints.dart` - Detecta prints en producción
- `coverage_gate.dart` - Cobertura mínima Domain+Data ≥ 40%
