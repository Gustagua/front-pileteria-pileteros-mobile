# GPG Mobile - Offline Storage

Cómo guarda la app sus datos en el teléfono para funcionar sin red. Todo vive en Hive (`hive_ce`, ver [`migracion-hive-ce.md`](migracion-hive-ce.md)); las fotos, como archivos en la carpeta de documentos.

> **La app no cifra los datos locales** (decisión de Cristian, 22/12/2026, mobile#146: «Por tema de optimizacion se saco cifrado»). Los boxes de datos (borradores, catálogos, cola de envío, sesión, ajustes, logs) se abren sin cifrar, y la propia cola de envío también ([`almacen-hive.md`](almacen-hive.md), [`cableado-del-motor.md`](cableado-del-motor.md)). **Los tokens de la sesión no están en Hive ni en `SharedPreferences`**: van a `flutter_secure_storage` (Keychain en iOS; en Android, preferencias cifradas por el sistema), ver §3.

---

## 1. Estrategia de datos

| Dato | Estrategia |
|---|---|
| **Catálogos** (hoteles, piscinas, productos, tareas, mediciones...) | Copia local que se actualiza con el cursor del servidor, dentro del ciclo del motor ([`bajada-de-catalogos.md`](bajada-de-catalogos.md)). Nunca se vacía para volver a llenar: «forzar» descarga a memoria y reemplaza al final. Cada catálogo guarda el dueño y se descarta si entra otro usuario. |
| **Reportes** (crear y enviar) | Primero un borrador; al enviar se encola en la cola única del motor y sube cuando hay red. Idempotente por `client_local_id` ([`pipeline-reportes.md`](pipeline-reportes.md)). |
| **Listado de reportes** (lectura) | Siempre remoto (RF5). No hay copia local de los listados. |
| **Visitas, productos agregados** | Van por la misma cola del motor ([`cambio-de-via-visitas.md`](cambio-de-via-visitas.md), [`cambio-de-via-productos.md`](cambio-de-via-productos.md)). La visita abierta se refleja en un caché local para la pantalla. |
| **Ajustes y avisos** | Las marcas de avisos persistentes (borradores apartados, almacén apartado) van en `settings_box`; las preferencias del piletero («Subir fotos solo con Wi-Fi», subida en segundo plano en Android, permiso de notificaciones) van en `shared_preferences`. |

Regla de fondo (ADR-005 de `docs-organizacion`): **nada se borra del teléfono hasta que el servidor confirma**.

---

## 2. Boxes que abre la app

Los nombres de la cola y de los boxes de uso común están en `lib/infra/storage/hive_boxes.dart` (`HiveBoxes`); el resto los abre `ServiceLocator` (`lib/core/service_locator.dart`).

| Box | Contenido | Se abre | Cifrado |
|---|---|---|---|
| `session` | `SessionModel`: usuario, email y vencimiento, **sin tokens** (ver §3) | Arranque (críticos) | No |
| `profile` | Perfil del piletero | Arranque (críticos) | No |
| `config` | Roles y cuentas del usuario como texto | Arranque (críticos) | No |
| `worker_logs_box` | Logs persistentes (`LogEntry`); descartable: si no abre se borra | Arranque (críticos) | No |
| `accounts`, `piscinas`, `propiedades`, `tareas`, `productos`, `marcas`, `categorias`, `unidades`, `propiedades_piscina`, `tareas_piscina`, `medicion_tipos`, `propiedad_mediciones` | Catálogos, un box por tipo | Diferido, tras el login | No |
| `sync_state` | Cursor de la bajada de catálogos y su dueño (fila `__bajada_de_catalogos__`) | Diferido | No |
| `report_drafts_box` (`HiveBoxes.drafts`) | Borradores de reportes (`ReportDraftModel`) | Diferido, con recuperación que nunca borra | No |
| `sync_jobs_box` (`HiveBoxes.syncJobs`) | La **cola única** del motor: un `SyncJob` como JSON por trabajo | Diferido (`initDeferredBoxes`), también con recuperación que nunca borra | No |
| `catalog_retired_box` (`HiveBoxes.retired`) | Marcas «dado de baja» del catálogo ([`bajada-de-catalogos.md`](bajada-de-catalogos.md)) | Diferido | No |
| `mappings` (`HiveBoxes.mappings`) | Marcas de cada reporte: `report_enqueued_<id>`, `report_<id>`, `report_discarded_<id>` | Diferido | No |
| `settings_box` (`HiveBoxes.settings`) | Marcas de los avisos persistentes: borradores apartados (`DraftsRecoveryNoticeStore`) y almacén de envío apartado (`SyncStoreNoticeStore`) | Cuando hace falta | No |
| `visita_state_box` (`HiveBoxes.visitaState`) | Visita activa (`VisitaActiva`): caché de la UI sin conexión | Diferido | No |

Los boxes de las colas viejas (`report_queue_box`, `report_queue_modular_box`, `visita_queue_box`, `add_product_queue_box`, `stock_usage_queue_box`, `notification_retry_queue_box`, `signed_queue`) y `worker_auth` **ya no se abren** ([`sin-cola-vieja.md`](sin-cola-vieja.md)). `worker_auth` se borra en cada arranque.

No hay un box de «detalle de reporte en caché»: el detalle se lee siempre del servidor (RF5).

---

## 3. Cifrado: qué hay y qué no

| Pieza | Qué es | Qué protege hoy |
|---|---|---|
| Sesión del SDK de Supabase (access y refresh token) | `flutter_secure_storage`, clave `sb-<ref>-auth-token`, por el `localStorage` propio `SecureSessionStorage` que recibe `Supabase.initialize` | Keychain en iOS (`first_unlock`: se lee con el teléfono bloqueado, después del primer desbloqueo); en Android, preferencias cifradas por el sistema. |
| Copia de los tokens de la app | `flutter_secure_storage` (`AuthLocalDataSourceImpl`, claves `access_token` y `refresh_token`) | Lo mismo. |
| LUS («Local Unlock Session», `lib/infra/auth/lus_key_service.dart`) | Verificador PBKDF2-HMAC-SHA256 de la contraseña (con sal y parámetros en `flutter_secure_storage`); sirve para desbloquear la app sin red | El desbloqueo local. No cifra los datos. |
| Borradores, catálogos, cola de envío, logs | Boxes comunes de Hive | Nada: texto plano en el almacenamiento privado de la app. |

### La sesión: migración, cierre y copia automática

- **Actualizar la app no cierra la sesión.** Las versiones anteriores dejaban la sesión del SDK en claro en `SharedPreferences` y el access token en el box `session`. La primera lectura los pasa al almacenamiento seguro y borra la copia en claro **recién cuando la nueva se pudo leer**; después compacta el box `session`, para que no queden en registros viejos del archivo.
- **Si la migración falla**, la sesión sigue valiendo como estaba (si el SDK renueva los tokens, se actualiza esa copia, para que el servidor no cierre la sesión por un refresh token usado) y se reintenta en el próximo arranque. No toca borradores ni la cola.
- **Cerrar sesión** borra todas las copias: la del SDK (segura y, si quedaba, en claro), las dos claves de la app y el box `session`.
- **iOS**: el llavero sobrevive a desinstalar la app. Si la app arranca sin sesión propia, la del SDK que quedó en el llavero se descarta antes de `Supabase.initialize`.
- **Copia automática de Android** (`res/xml/backup_rules.xml` hasta Android 11 y `data_extraction_rules.xml` desde Android 12): quedan afuera `FlutterSecureStorage.xml`, `FlutterSecureKeyStorage.xml` y `FlutterSharedPreferences.xml`, donde el SDK guardaba la sesión. Android excluye archivos enteros: con el último tampoco se copian las preferencias de `shared_preferences` (correo recordado, ajustes de subida, aviso de permisos). El resto se copia como antes.

### El desbloqueo sin conexión (LUS)

- **Una sola configuración.** El LUS y la sesión usan la misma instancia (`kAppSecureStorage`, `lib/infra/auth/secure_session_storage.dart`). No crear otra `FlutterSecureStorage` con otras opciones: en Android, cualquier llamada cifrada mueve las entradas de las demás a las preferencias cifradas y quien lee sin esa opción deja de verlas (mobile#139).
- **Actualizar la app** encuentra los datos de las versiones anteriores, estén movidos (Android) o guardados con otra accesibilidad (iOS).
- **Cerrar sesión** los borra **desde esta versión**. En iOS el borrado no filtra por accesibilidad, para alcanzar también los guardados antes. En Android, el cierre de sesión de las versiones anteriores no los borraba: al actualizar, esa contraseña vuelve a abrir la app hasta el próximo cierre de sesión.
- **Cada ingreso contra el servidor los reemplaza** por la contraseña que el servidor aceptó.
- **Contraseña que no coincide con lo guardado**: con conexión decide el servidor (lo guardado puede ser de otra contraseña o de otra cuenta; las versiones anteriores, en Android, no lo borraban al cerrar sesión). Sin conexión, o si el servidor no llega a contestar, se rechaza con «Contraseña incorrecta…».
- El ingreso con contraseña aparece cuando no hay sesión guardada. Con sesión guardada, la app abre directo, con o sin conexión.

- **De quién son.** Junto al verificador se guarda el id y el correo de quien lo activó (`lus_owner_v1`). Sin sesión guardada, el ingreso sin conexión deja todo a su nombre; con otro correo, decide el servidor.

Lo que sí protege al dato es que el almacenamiento de la app es privado del sistema operativo y que la autoridad de permisos es la RLS del servidor, no el teléfono.

Lo que quedaba del cifrado (el box `encrypted_credentials` y la clave `lus_enc_key_v1`) se borra del teléfono al arrancar.

### Sin sesión y sin señal

Con la contraseña correcta y el correo de quien activó el desbloqueo, el piletero entra aunque el teléfono haya perdido la sesión (mobile#146):

- El ingreso, la salida y los borradores se cargan a su nombre.
- La cola espera hasta tener señal y sesión: el motor solo envía lo del usuario con sesión en el SDK.
- Al volver la señal se intenta renovar la sesión. Si no hay nada que renovar, el aviso de arriba de Home pide iniciar sesión; el toque lleva al ingreso sin borrar nada.
- La visita abierta, los borradores y la cola son de cada usuario: otro que entre en el mismo teléfono no los ve ni los envía.

---

## 4. Adaptadores de Hive

- Los modelos son `@HiveType`/`@HiveField` con adaptadores generados (`*.g.dart`, `hive_ce_generator`) y registrados **a mano** en `lib/core/di/hive_adapters.dart` (`registerHiveAdapters()`, antes de abrir cualquier box). `build.yaml` apaga el registrador automático.
- Los `typeId` en uso son los de los `@HiveType` de cada modelo (hoy: catálogos y relaciones 0-8, 20, 22, 24 y 54; borradores 10-14 y 19; sync y sesión 31-33; visita activa 65; logs 71).
- **Reservados, no se reusan**: 15, 17, 18, 60, 64, 69 y 70 (colas viejas retiradas en SYNC-40). El 21 fue `TaskConfigModel` y se unificó en `TareaPiscinaModel`. Tampoco 30, 34, 35, 40-43 ni 66-68: eran modelos sin uso, borrados en mobile#134.
- Un campo nuevo en un modelo con `.g.dart` commiteado se puede agregar a mano (nuevo `HiveField`, leer con valor por defecto para registros viejos): así se agregó `ReportDraftModel.ownerId` (campo 16).
- La cola del motor **no usa adaptadores**: cada trabajo es su JSON (`SyncJob.toJson`), así el formato es el del paquete `packages/sync_engine` y no depende de Hive.

---

## 5. Catálogos

Un box tipado por catálogo, con la clave de cada entidad. Se actualizan con `CatalogRepositoryImpl.syncAll/forceResync` leyendo `pileteria.get_catalog_changes` con el cursor del servidor; las bajas se aplican; si entra otro usuario se descarta el catálogo anterior. El detalle completo está en [`bajada-de-catalogos.md`](bajada-de-catalogos.md); el esquema de los modelos, en [`schema-local.md`](schema-local.md).

Las relaciones (tareas y propiedades por piscina, mediciones) son boxes propios (`tareas_piscina`, `propiedades_piscina`, `propiedad_mediciones`), no un box de relaciones con claves compuestas.

---

## 6. Borradores

`ReportDraftModel` (typeId 10, box `report_drafts_box`): `localId` (`<piscina>_<ms>`, es el `client_local_id` del reporte), `piscinaId`, `cuentaId`, `fechaVisita`, listas de mediciones, propiedades, tareas y productos, `observacionGeneral`, `fotosPaths`, `status`, fechas, `schemaVersion`, `estadoPiscina`, `marcaId` y `ownerId` (el usuario que lo creó; [`borradores-con-dueno.md`](borradores-con-dueno.md)).

Estados (`DraftStatus`, typeId 19): `empty`, `inProgress`, `complete`. No existe un estado «enviado»: enviar encola los trabajos y marca el borrador `complete` (primero los trabajos, después la marca: `enqueueThenMarkComplete`). Que el servidor lo recibió lo dice la marca `report_<id>` del box `mappings`.

Limpieza (`cleanupOldDrafts`, `lib/infra/sync/draft_cleanup.dart`, la corre el ciclo del motor): a los 7 días de creado se borran los `empty` siempre y los `complete` solo si el servidor confirmó el reporte (`report_<id>`) o el piletero lo descartó (`report_discarded_<id>`). Un borrador `complete` sin confirmación se conserva. Detalle y orden en [`cambio-de-via-reportes.md`](cambio-de-via-reportes.md).

Al salir de un hotel con borradores sin enviar no se borra nada sin avisar: ver [`salida-con-borradores.md`](salida-con-borradores.md). Cerrar sesión no borra los borradores.

---

## 7. La cola de envío

Un solo box (`sync_jobs_box`) con todos los trabajos (reporte, foto, producto, entrada y salida de visita), con `__meta__` para la última secuencia. Es el almacén del motor: [`almacen-hive.md`](almacen-hive.md). Qué es un trabajo y cómo se reintenta: [`queue-architecture.md`](queue-architecture.md) y [`retry-system.md`](retry-system.md).

Si un box (borradores o cola) no abre, **no se borra**: el archivo se renombra al lado (`<box>.hive.corrupto-<fecha>`), se rescata lo legible y la app avisa al piletero (`safe_box_opener.dart`; avisos en [`cambio-de-via-reportes.md`](cambio-de-via-reportes.md)).

---

## 8. Fotos

Las fotos son archivos, no están en Hive. Se guardan **a calidad plena, sin recodificar** (decisión de Cristian, 18/12/2026) en la carpeta de documentos de la app: `<documentos>/report_photos/<reporte>_<microsegundos>_<n>.<ext>` (`PhotoCaptureService`).

Ciclo de vida:

1. **Captura**: se copia la foto a `report_photos/`. La ruta absoluta queda en `ReportDraftModel.fotosPaths`.
2. **Enviar**: cada foto se encola como trabajo `photo` con su ruta **relativa** (`report_photos/<archivo>`), así un cambio del contenedor de iOS no la rompe.
3. **Subida**: el subidor firma, hace el `PUT` y confirma; **nunca borra el archivo** ([`subidor-de-fotos.md`](subidor-de-fotos.md)).
4. **Barrido**: `PhotoFileSweeper` borra solo las fotos que el servidor informó vinculadas hace más de 72 h y que ningún borrador ni trabajo nombra ([`limpieza-de-fotos.md`](limpieza-de-fotos.md)).
5. Si algo falla, el archivo se conserva para reintentar.

---

## 9. Migraciones de datos locales

No hay un mecanismo de migraciones por versión de esquema: los cambios de modelo se resuelven con campos nuevos opcionales (valor por defecto al leer un registro viejo) y `schemaVersion` en el borrador. Los cambios de cola viejos no se migraron (decisión «Usuarios hoy», 18/12/2026: sin usuarios, sin compatibilidad); ver [`sin-cola-vieja.md`](sin-cola-vieja.md). El paso de Hive 2 a `hive_ce` no cambió el formato de ningún archivo.

---

## 10. Testing con Hive

- Cada test arma su carpeta temporal e inicia Hive ahí (`Hive.init(dir.path)`), registra los adaptadores que necesita (`registerHiveAdapters()` es idempotente) y borra al terminar.
- En `testWidgets` el disco real de Hive no avanza con el reloj falso: para widgets se usa un `Box` en memoria; Hive real, fuera de `testWidgets`.
- Un modelo nuevo con `.g.dart` tiene que sumar su prueba de lectura de registros viejos (ver `test/infra/storage/migracion_hive_ce_test.dart`, con boxes escritos por Hive 2.2.3 en `test/fixtures/hive2/`).
- Estrategia general de tests: [`testing.md`](testing.md).
