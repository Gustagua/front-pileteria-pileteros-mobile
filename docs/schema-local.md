# GPG Mobile - Schema Local (Hive)

Los modelos que la app guarda en Hive, tal como están en el código. Para qué box guarda qué y cómo se limpia, ver [`offline-storage.md`](offline-storage.md). Este documento se arma desde los `@HiveType` / `@HiveField` de `lib/infra/storage/adapters/` y `lib/infra/cache/`: si cambia un modelo, cambia la tabla.

> **Cifrado.** Ninguno de estos modelos se guarda cifrado: todos los boxes se abren sin `encryptionCipher`. El único box cifrado de la app es `encrypted_credentials` (clave derivada de LUS), que hoy no guarda nada. La sesión tampoco está protegida: el SDK de Supabase la guarda en claro en `SharedPreferences` (access y refresh token). En Hive, `SessionModel.refreshToken` existe pero la app lo deja en `null` y escribe una copia en `flutter_secure_storage`. Ver §3 de `offline-storage.md`.

> **La cola de envío no tiene modelos de Hive.** El box `sync_jobs_box` guarda cada trabajo del motor como su JSON (`SyncJob.toJson`, paquete `packages/sync_engine`) bajo su id: ver [`almacen-hive.md`](almacen-hive.md) y [`queue-architecture.md`](queue-architecture.md). Los modelos de las colas viejas (`ReportQueueItem`, `VisitaQueueItem`, `AddProductQueueItem`, `StockUsageQueueItem`, `NotificationRetryItem`, `QueueItemModel`) se retiraron en SYNC-40 ([`sin-cola-vieja.md`](sin-cola-vieja.md)).

---

## 1. Boxes y modelos

| Box | Modelo | Clave |
|---|---|---|
| `session` | `SessionModel` | `current_session` |
| `profile` | `WorkerProfileModel` | `current_profile` |
| `config` | valores sueltos (`dynamic`) | `user_roles`, `user_cuentas` |
| `accounts` | `AccountModel` | id de la cuenta (texto) |
| `piscinas`, `propiedades`, `tareas`, `productos`, `marcas`, `categorias`, `unidades`, `medicion_tipos` | `PiscinaModel`, `PropiedadModel`, `TareaModel`, `ProductoModel`, `MarcaModel`, `CategoriaModel`, `UnidadMedidaModel`, `MedicionTipoModel` | id como texto |
| `propiedades_piscina` | `PropiedadPiscinaModel` | `<piscinaId>_<propiedadId>` |
| `tareas_piscina` | `TareaPiscinaModel` | `<piscinaId>_<tareaId>` |
| `propiedad_mediciones` | `PropiedadMedicionModel` | `<propiedadId>_<medicionTipoId>` |
| `sync_state` | `SyncStateModel` | nombre del catálogo; la bajada con cursor del servidor usa la fila `__bajada_de_catalogos__` |
| `report_drafts_box` | `ReportDraftModel` | `localId` (`<piscinaId>_<ms>`) |
| `visita_state_box` | `VisitaActiva` | `visita_activa` |
| `mappings` | texto (`dynamic`) | `report_enqueued_<id>`, `report_<id>`, `report_discarded_<id>` |
| `settings_box` | texto (`dynamic`) | marcas de avisos persistentes |
| `sync_jobs_box` | `String` (JSON de `SyncJob`) | id del trabajo; `__meta__` guarda la última secuencia |
| `worker_logs_box` | `LogEntry` | automática |

Definidos pero **sin box que los abra** hoy: `UserCuentaModel`, `UserPreferencesModel` (las preferencias están en `shared_preferences`), `ReportDetailCacheModel` con sus tres ítems (el detalle de un reporte se lee siempre del servidor, RF5) y los modelos de la caché local de notificaciones (`NotificationLocalState` y compañía). Se borran en [mobile#134](http://localhost:3000/Gustagua/front-pileteria-pileteros-mobile/issues/134) (decisión del orquestador, 22/12/2026, mobile#132); sus `typeId` quedan reservados.

## 2. `typeId`

Son los de cada `@HiveType`; los registra a mano `registerHiveAdapters()` (`lib/core/di/hive_adapters.dart`).

| `typeId` | Modelo |
|---|---|
| 0-8 | `AccountModel`, `PiscinaModel`, `TareaModel`, `WorkerProfileModel`, `PropiedadModel`, `ProductoModel`, `CategoriaModel`, `MarcaModel`, `UnidadMedidaModel` |
| 10-14, 19 | `ReportDraftModel`, `DraftPropiedadItem`, `DraftTareaItem`, `DraftProductoItem`, `DraftMedicionItem`, `DraftStatus` |
| 20, 22, 24 | `TareaPiscinaModel`, `PropiedadPiscinaModel`, `PropiedadMedicionModel` |
| 30-35 | `UserCuentaModel`, `SyncStateModel`, `SyncStatus`, `SessionModel`, `UserPreferencesModel`, `AppThemeMode` |
| 40-43 | `ReportDetailCacheModel` y sus ítems |
| 54 | `MedicionTipoModel` |
| 65-68 | `VisitaActiva`, caché de notificaciones |
| 71 | `LogEntry` |
| **15, 17, 18, 60, 64, 69, 70** | **Reservados, no se reusan**: eran de las colas viejas (retiradas en SYNC-40) |
| 21 | Era `TaskConfigModel` (unificado en `TareaPiscinaModel`); no se reusa |

Un `typeId` o un número de campo nunca se reasigna: un dato viejo en un teléfono se leería como otra cosa.

---

## 3. Modelos

Todos terminan en `*.g.dart` generados con `hive_ce_generator` (`dart run build_runner build --delete-conflicting-outputs`). Un campo que falta en un registro viejo toma su valor por defecto al leer. El detalle de cada campo (comentarios, conversiones `fromEntity` / `toEntity`) está en el archivo fuente.

### Catálogos

**`AccountModel`** (typeId 0, `lib/infra/storage/adapters/account_model.dart`)

Modelo Hive para cuentas de clientes. Corresponde a la entidad `Cuenta` del core (tabla clients.cuentas).

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `id` |
| 1 | `String` | `nombre` |
| 2 | `String?` | `direccion` |
| 3 | `String?` | `telefono` |
| 4 | `String?` | `email` |
| 5 | `String` | `tipo` |
| 6 | `bool` | `activo` |
| 7 | `DateTime` | `updatedAt` |
| 8 | `int` | `schemaVersion` |

**`PiscinaModel`** (typeId 1, `lib/infra/storage/adapters/piscina_model.dart`)

Modelo Hive para piscinas.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `id` |
| 1 | `String` | `cuentaId` |
| 2 | `String` | `nombre` |
| 3 | `String?` | `ubicacion` |
| 4 | `int?` | `litros` |
| 5 | `int?` | `superficieM2` |
| 6 | `String?` | `descripcion` |
| 7 | `bool` | `activo` |
| 8 | `DateTime` | `updatedAt` |
| 9 | `DateTime` | `createdAt` |

**`TareaModel`** (typeId 2, `lib/infra/storage/adapters/tarea_model.dart`)

Modelo Hive para tareas (catálogo global de tareas disponibles).

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `id` |
| 1 | `String` | `nombre` |
| 2 | `String?` | `descripcion` |
| 3 | `String?` | `instrucciones` |
| 4 | `int` | `orden` |
| 5 | `bool` | `requiereFoto` |
| 6 | `bool` | `activo` |
| 7 | `DateTime` | `updatedAt` |
| 8 | `DateTime` | `createdAt` |

**`PropiedadModel`** (typeId 4, `lib/infra/storage/adapters/propiedad_model.dart`)

Modelo Hive para propiedades (catálogo global de propiedades de piscina).

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `id` |
| 1 | `String` | `codigo` |
| 2 | `String` | `nombre` |
| 3 | `String?` | `descripcion` |
| 4 | `String?` | `icono` |
| 5 | `bool` | `activo` |
| 6 | `DateTime` | `updatedAt` |
| 7 | `DateTime` | `createdAt` |

**`ProductoModel`** (typeId 5, `lib/infra/storage/adapters/producto_model.dart`)

Modelo Hive para productos químicos. Corresponde a la entidad `Item` del core (tabla stock.items).

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `id` |
| 1 | `String` | `nombre` |
| 2 | `String?` | `descripcion` |
| 3 | `int?` | `marcaId` |
| 4 | `int` | `categoriaId` |
| 5 | `int?` | `unidadMedidaId` |
| 6 | `String?` | `codigo` |
| 7 | `double?` | `concentracion` |
| 8 | `String` | `tipo` |
| 9 | `bool` | `activo` |
| 10 | `DateTime` | `updatedAt` |
| 11 | `int` | `schemaVersion` |

**`CategoriaModel`** (typeId 6, `lib/infra/storage/adapters/categoria_model.dart`)

Modelo Hive para categorías de productos.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `id` |
| 1 | `String` | `nombre` |
| 2 | `String?` | `descripcion` |
| 3 | `int?` | `categoriaPadreId` |
| 4 | `int` | `orden` |
| 5 | `bool` | `activo` |
| 6 | `DateTime` | `updatedAt` |
| 7 | `int` | `schemaVersion` |

**`MarcaModel`** (typeId 7, `lib/infra/storage/adapters/marca_model.dart`)

Modelo Hive para marcas de productos.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `id` |
| 1 | `String` | `nombre` |
| 2 | `String?` | `descripcion` |
| 3 | `String?` | `logoUrl` |
| 4 | `bool` | `activo` |
| 5 | `DateTime` | `updatedAt` |
| 6 | `int` | `schemaVersion` |

**`UnidadMedidaModel`** (typeId 8, `lib/infra/storage/adapters/unidad_medida_model.dart`)

Modelo Hive para unidades de medida.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `id` |
| 1 | `String` | `nombre` |
| 2 | `String` | `abreviatura` |
| 3 | `String?` | `tipo` |
| 4 | `bool` | `activo` |
| 5 | `DateTime` | `updatedAt` |
| 6 | `int` | `schemaVersion` |

**`MedicionTipoModel`** (typeId 54, `lib/infra/storage/adapters/medicion_tipo_model.dart`)

Modelo Hive para tipos de medición con rangos configurables.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `id` |
| 1 | `String` | `codigo` |
| 2 | `String` | `nombre` |
| 3 | `String?` | `unidad` |
| 4 | `String` | `tipoValor` |
| 5 | `List<String>?` | `enumValores` |
| 6 | `double?` | `valorMin` |
| 7 | `double?` | `valorMax` |
| 8 | `double?` | `rangoCriticoBajo` |
| 9 | `double?` | `rangoWarningBajo` |
| 10 | `double?` | `rangoIdealMin` |
| 11 | `double?` | `rangoIdealMax` |
| 12 | `double?` | `rangoWarningAlto` |
| 13 | `double?` | `rangoCriticoAlto` |
| 14 | `String?` | `icono` |
| 15 | `int` | `orden` |
| 16 | `bool` | `activo` |
| 17 | `DateTime` | `updatedAt` |
| 18 | `DateTime` | `createdAt` |

### Relaciones

**`TareaPiscinaModel`** (typeId 20, `lib/infra/storage/adapters/tarea_piscina_model.dart`)

Modelo Hive para relación tarea-piscina con configuración de scheduling.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `tareaId` |
| 1 | `int` | `piscinaId` |
| 2 | `bool` | `obligatorio` |
| 3 | `DateTime` | `updatedAt` |
| 4 | `int` | `schemaVersion` |
| 5 | `String?` | `tipoFrecuencia` |
| 6 | `List<int>?` | `diasSemana` |
| 7 | `int` | `intervalo` |
| 8 | `int?` | `prioridad` |
| 9 | `DateTime?` | `ultimaEjecucion` |
| 10 | `bool` | `activo` |
| 11 | `int?` | `diaDelMes` |

**`PropiedadPiscinaModel`** (typeId 22, `lib/infra/storage/adapters/propiedad_piscina_model.dart`)

Modelo Hive para relación propiedad-piscina.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `propiedadId` |
| 1 | `int` | `piscinaId` |
| 2 | `Map<String, dynamic>` | `metadata` |
| 3 | `DateTime` | `updatedAt` |
| 4 | `int` | `schemaVersion` |

**`PropiedadMedicionModel`** (typeId 24, `lib/infra/storage/adapters/propiedad_medicion_model.dart`)

Modelo Hive para relación propiedad ↔ medición.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `propiedadId` |
| 1 | `int` | `medicionTipoId` |
| 2 | `bool` | `obligatoria` |
| 3 | `int` | `orden` |
| 4 | `String?` | `rangosOverrideJson` |
| 5 | `DateTime` | `updatedAt` |

### Usuario, sesión y sincronización

**`WorkerProfileModel`** (typeId 3, `lib/infra/storage/adapters/worker_profile_model.dart`)

Modelo Hive para el perfil del trabajador autenticado.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `id` |
| 1 | `String?` | `nombre` |
| 2 | `String?` | `apellido` |
| 3 | `String?` | `email` |
| 4 | `String?` | `telefono` |
| 5 | `List<String>` | `roles` |
| 6 | `bool` | `activo` |
| 7 | `DateTime` | `updatedAt` |
| 8 | `int` | `schemaVersion` |

**`UserCuentaModel`** (typeId 30, `lib/infra/storage/adapters/user_cuenta_model.dart`)

Modelo Hive para relación usuario-cuenta (qué cuentas atiende el piletero).

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `id` |
| 1 | `String` | `userId` |
| 2 | `String` | `cuentaId` |
| 3 | `bool` | `activo` |
| 4 | `DateTime` | `updatedAt` |
| 5 | `int` | `schemaVersion` |

**`SyncStateModel`** (typeId 31, `lib/infra/storage/adapters/sync_state_model.dart`)

Modelo Hive para estado de sincronización de catálogos.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `catalogName` |
| 1 | `DateTime?` | `lastSyncAt` |
| 2 | `DateTime?` | `lastUpdatedAt` |
| 3 | `SyncStatus` | `status` |
| 4 | `String?` | `errorMessage` |
| 5 | `int` | `syncCount` |
| 6 | `int` | `itemCount` |
| 7 | `Duration?` | `lastSyncDuration` |
| 8 | `DateTime` | `updatedAt` |
| 9 | `int` | `schemaVersion` |
| 10 | `int` | `localVersion` |
| 11 | `String?` | `serverCursor` |
| 12 | `String?` | `ownerId` |

**`SyncStatus`** (typeId 32, `lib/infra/storage/adapters/sync_state_model.dart`)

Estado de sincronización de un catálogo.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `` | `idle` |
| 1 | `` | `syncing` |
| 2 | `` | `success` |
| 3 | `` | `error` |

**`SessionModel`** (typeId 33, `lib/infra/storage/adapters/session_model.dart`)

Modelo Hive para sesión del usuario. Se guarda **sin cifrar** en el box `session`.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `userId` |
| 1 | `String?` | `accessToken` |
| 2 | `String?` | `refreshToken` |
| 3 | `DateTime?` | `expiresAt` |
| 4 | `String?` | `email` |
| 5 | `DateTime?` | `lastActivityAt` |
| 6 | `String?` | `deviceId` |
| 7 | `int` | `schemaVersion` |

**`UserPreferencesModel`** (typeId 34, `lib/infra/storage/adapters/user_preferences_model.dart`)

Modelo Hive para preferencias del usuario.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `id` |
| 1 | `AppThemeMode` | `themeMode` |
| 2 | `bool` | `notificationsEnabled` |
| 3 | `bool` | `autoSyncEnabled` |
| 4 | `int` | `autoSyncIntervalMinutes` |
| 5 | `bool` | `wifiOnlySync` |
| 6 | `String?` | `defaultCuentaId` |
| 7 | `bool` | `showCompletedTasks` |
| 8 | `bool` | `vibrationEnabled` |
| 9 | `String` | `locale` |
| 10 | `DateTime` | `updatedAt` |
| 11 | `int` | `schemaVersion` |

**`AppThemeMode`** (typeId 35, `lib/infra/storage/adapters/user_preferences_model.dart`)

Tema de la aplicación.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `` | `system` |
| 1 | `` | `light` |
| 2 | `` | `dark` |
| 3 | `` | `highContrastLight` |
| 4 | `` | `highContrastDark` |

### Borradores

**`ReportDraftModel`** (typeId 10, `lib/infra/storage/adapters/report_draft_model.dart`)

Modelo Hive para borradores de reportes. Se guardan **sin cifrar** en el box `report_drafts_box`.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `localId` |
| 1 | `String` | `piscinaId` |
| 2 | `String` | `cuentaId` |
| 3 | `DateTime` | `fechaVisita` |
| 4 | `List<DraftPropiedadItem>` | `propiedades` |
| 5 | `List<DraftTareaItem>` | `tareas` |
| 6 | `List<DraftProductoItem>` | `productos` |
| 7 | `String?` | `observacionGeneral` |
| 8 | `List<String>` | `fotosPaths` |
| 9 | `DraftStatus` | `status` |
| 10 | `DateTime` | `createdAt` |
| 11 | `DateTime` | `updatedAt` |
| 12 | `int` | `schemaVersion` |
| 13 | `List<DraftMedicionItem>` | `mediciones` |
| 14 | `int?` | `estadoPiscina` |
| 15 | `int?` | `marcaId` |
| 16 | `String?` | `ownerId` |

**`DraftPropiedadItem`** (typeId 11, `lib/infra/storage/adapters/report_draft_model.dart`)

Item de propiedad en un borrador. @deprecated Usar DraftMedicionItem para mediciones flexibles.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `propiedadId` |
| 1 | `double?` | `valor` |
| 2 | `String?` | `observacion` |
| 3 | `DateTime?` | `medidoAt` |

**`DraftTareaItem`** (typeId 12, `lib/infra/storage/adapters/report_draft_model.dart`)

Item de tarea en un borrador.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `tareaId` |
| 1 | `bool` | `completada` |
| 2 | `double?` | `valor` |
| 3 | `String?` | `observacion` |
| 4 | `DateTime?` | `realizadaAt` |

**`DraftProductoItem`** (typeId 13, `lib/infra/storage/adapters/report_draft_model.dart`)

Item de producto aplicado en un borrador.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `productoId` |
| 1 | `double` | `cantidad` |
| 2 | `String?` | `unidadMedidaId` |
| 3 | `String?` | `observacion` |

**`DraftMedicionItem`** (typeId 14, `lib/infra/storage/adapters/report_draft_model.dart`)

Item de medición en un borrador (mediciones flexibles v2).

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `medicionTipoId` |
| 1 | `double?` | `valorNumerico` |
| 2 | `String?` | `valorEnum` |
| 3 | `String?` | `observacion` |
| 4 | `DateTime?` | `medidoAt` |

**`DraftStatus`** (typeId 19, `lib/infra/storage/adapters/report_draft_model.dart`)

Estado del borrador de reporte.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `` | `empty` |
| 1 | `` | `inProgress` |
| 2 | `` | `complete` |

### Otros modelos

**`VisitaActiva`** (typeId 65, `lib/infra/cache/visita_state_cache.dart`)

Estado de la visita activa guardado localmente.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `visitaId` |
| 1 | `String` | `cuentaId` |
| 2 | `String` | `cuentaNombre` |
| 3 | `String` | `pileteroId` |
| 4 | `DateTime` | `entradaTimestamp` |

**`ReportDetailCacheModel`** (typeId 40, `lib/infra/storage/adapters/report_detail_cache_model.dart`)

Modelo Hive para cache de detalles de reportes remotos. Usado para mostrar reportes históricos sin conexión.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `reporteId` |
| 1 | `String` | `piscinaId` |
| 2 | `String` | `piscinaNombre` |
| 3 | `String` | `cuentaId` |
| 4 | `String` | `cuentaNombre` |
| 5 | `DateTime` | `fechaVisita` |
| 6 | `String?` | `pileteroNombre` |
| 7 | `String?` | `observacionGeneral` |
| 8 | `List<CachedPropiedadItem>` | `propiedades` |
| 9 | `List<CachedTareaItem>` | `tareas` |
| 10 | `List<CachedProductoItem>` | `productos` |
| 11 | `List<String>` | `fotosUrls` |
| 12 | `String?` | `estado` |
| 13 | `DateTime` | `cachedAt` |
| 14 | `DateTime?` | `expiresAt` |
| 15 | `int` | `schemaVersion` |

**`CachedPropiedadItem`** (typeId 41, `lib/infra/storage/adapters/report_detail_cache_model.dart`)

Item de propiedad cacheado.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `nombre` |
| 1 | `double?` | `valor` |
| 2 | `String?` | `unidad` |
| 3 | `String?` | `observacion` |
| 4 | `bool` | `enRango` |

**`CachedTareaItem`** (typeId 42, `lib/infra/storage/adapters/report_detail_cache_model.dart`)

Item de tarea cacheado.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `nombre` |
| 1 | `bool` | `completada` |
| 2 | `double?` | `valor` |
| 3 | `String?` | `observacion` |

**`CachedProductoItem`** (typeId 43, `lib/infra/storage/adapters/report_detail_cache_model.dart`)

Item de producto cacheado.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `String` | `nombre` |
| 1 | `double` | `cantidad` |
| 2 | `String?` | `unidad` |
| 3 | `String?` | `observacion` |

**`NotificationLocalState`** (typeId 66, `lib/infra/cache/notification_local_cache.dart`)

Estado local de una notificación.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `int` | `notificationId` |
| 1 | `bool` | `isReadLocally` |
| 2 | `bool` | `isDeletedLocally` |
| 3 | `DateTime` | `lastModified` |

**`NotificationBatchAction`** (typeId 67, `lib/infra/cache/notification_local_cache.dart`)

Acciones batch sobre notificaciones.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `NotificationBatchActionType` | `action` |
| 1 | `DateTime` | `timestamp` |

**`NotificationBatchActionType`** (typeId 68, `lib/infra/cache/notification_local_cache.dart`)

Tipos de acciones batch.

| Campo | Tipo | Nombre |
|---|---|---|
| 0 | `` | `markAllAsRead` |
| 1 | `` | `deleteAll` |
| 2 | `` | `deleteRead` |

---

## 4. Consultas y claves

- Los catálogos se leen filtrando los valores del box (`box.values.where(...)`): son pocos (decenas o cientos de filas) y no hay índices.
- Las relaciones usan clave compuesta como texto (ver §1) para que `putAll` las reemplace sin duplicar.
- Un borrador se identifica por su `localId`; el `ownerId` decide quién lo ve ([`borradores-con-dueno.md`](borradores-con-dueno.md)).
- `SyncStateModel` guarda por catálogo cuándo se bajó, cuántas veces y, para la bajada actual, el cursor opaco del servidor y el usuario al que pertenece ([`bajada-de-catalogos.md`](bajada-de-catalogos.md)). `lastSyncDuration` (un `Duration`) siempre se guarda en `null`: Hive 2 no sabía guardarlo y no se agregó adaptador ([`migracion-hive-ce.md`](migracion-hive-ce.md)).

## 5. Versionado y cambios de modelo

- No hay un número de versión del esquema que dispare migraciones. Los cambios de modelo son aditivos: un campo nuevo opcional con valor por defecto al leer registros viejos (así se agregó `ReportDraftModel.ownerId`, `HiveField(16)`, con el `.g.dart` editado a mano). `schemaVersion` en varios modelos es informativo.
- Nunca se borra un box dañado: se aparta y se avisa (`openBoxPreservingCorrupt`, ver [`almacen-hive.md`](almacen-hive.md)).
- El cambio de `hive` a `hive_ce` no cambió formatos ([`migracion-hive-ce.md`](migracion-hive-ce.md)); `test/infra/storage/migracion_hive_ce_test.dart` abre con `hive_ce` boxes escritos por Hive 2.2.3 (`test/fixtures/hive2/`).

## 6. Ciclo de vida de los datos

| Dato | Se crea | Se reemplaza | Se borra |
|---|---|---|---|
| Catálogos | Bajada con el cursor del servidor | En cada bajada (altas, cambios y bajas) | Al entrar otro usuario, o con «forzar» (descarga a memoria y reemplaza al final) |
| Borrador | Al abrir el reporte de una piscina del día (`getOrCreateDraft`; se guarda en el primer cambio) | Cada guardado | Lo borra el piletero («Borrarlos», descartar) o la limpieza a los 7 días: `empty` siempre, `complete` solo con el reporte confirmado o descartado |
| Trabajos de envío | Al enviar un reporte, agregar un producto o registrar una visita | Por el motor (estado, intentos, resultado) | Purga de los `done` a los 7 días; el piletero puede descartar uno inválido |
| Fotos (archivos) | Captura | No | Barrido: vinculadas hace más de 72 h que nadie nombra ([`limpieza-de-fotos.md`](limpieza-de-fotos.md)) |
| Sesión | Login | Renovación | Cerrar sesión (bloqueado si hay reportes o fotos sin enviar: [`cierre-de-sesion.md`](cierre-de-sesion.md)) |

## 7. Testing

Los tests de almacenamiento arman una carpeta temporal, inician Hive ahí y registran los adaptadores (`registerHiveAdapters()` es idempotente). En `testWidgets`, Hive real no avanza con el reloj falso: usar un `Box` en memoria. Ver [`testing.md`](testing.md) y `test/infra/storage/`.
