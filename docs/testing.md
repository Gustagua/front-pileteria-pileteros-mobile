# GPG Mobile - Testing

Cómo se prueba la app y qué hay hoy. Todo corre en Docker, con la imagen de desarrollo del repo (`compose.dev.yml`, servicio `flutter`).

---

## 1. Cómo se corre

| Qué | Comando (dentro del contenedor: `docker compose -f compose.dev.yml run --rm flutter …`) |
|---|---|
| **El check completo** (el mismo de CI) | `./bin/check.sh` |
| Solo unos tests | `flutter test --reporter expanded test/infra/sync/jobs/report_job_enqueuer_test.dart` |
| Por nombre | `flutter test --plain-name 'texto del test'` |
| Solo el paquete del motor | `bash -c 'cd packages/sync_engine && dart pub get && dart test'` |
| Un caso del caos con semilla | `bash -c 'cd packages/sync_engine && dart test test/engine/caos_test.dart -N "semilla 42"'` |
| Contrato contra el servidor real | `bash bin/contrato.sh` (en el host, no en el contenedor; ver §6) |

`bin/check.sh` hace, en este orden: verifica que `.flutter-version`, `dockerfile.dev`, `codemagic.yaml` y `pubspec.yaml` coincidan; `flutter pub get`; `flutter analyze lib test --no-fatal-infos` (los warnings cortan, las infos no: [`lint-baseline.md`](lint-baseline.md)); todos los `*_test.dart` salvo `test/integration/*` y `test/contrato/*`; y `dart analyze --fatal-infos` más `dart test` en `packages/sync_engine`. En CI de PR corre el mismo script (`ci / check (pull_request)`).

Mientras se itera, correr solo lo tocado y dejar la suite completa a CI, salvo que el cambio toque dependencias, `dockerfile.dev`, `analysis_options.yaml` o algo que usa casi todo.

---

## 2. Estructura de los tests

Los tests espejean `lib/`:

```
test/
├── application/usecases/     # casos de uso con repositorios falsos
├── data/                     # repositorios, datasources y servicios (catálogos con servidor falso y Hive real)
├── domain/                   # entidades, servicios y Result
├── infra/                    # storage, auth, notificaciones y, sobre todo, infra/sync/ (motor, adaptadores, trabajos, runtime…)
├── presentation/             # viewmodels y widgets por feature
├── qa/                       # tests que escribe QA sobre una vista o un cambio (casos límite y estados)
├── estructura/               # guardas del código: tamaño de archivos de presentación, `catch` vacíos
├── contrato/                 # contra Postgres + PostgREST reales; fuera del check (§6)
├── integration/              # necesitan un Supabase real; fuera del check
└── fixtures/hive2/           # boxes escritos por Hive 2.2.3 (prueba de la migración a hive_ce)
packages/sync_engine/test/    # el motor, Dart puro, con `dart test`
```

Nombres: `<cosa>_test.dart`; el test de QA de un cambio, `<tema>_qa_test.dart`.

Algunos tests usan un tag entre corchetes al inicio del nombre (`[UC]`, `[VO]`, `[ENTITY]`, `[QUEUE]`, `[WIDGET]`…) para poder filtrar con `--plain-name`; no es obligatorio y no hay tags de `flutter test` configurados.

---

## 3. Dobles y utilidades

- **Mocks**: `mocktail` (único paquete de mocks). `registerFallbackValue(...)` para los argumentos de tipo no nativo. En un mock de `Future`, `thenAnswer`, no `thenReturn`. Preferir **fakes** a mano cuando el puerto es chico.
- **El motor**: `package:sync_engine/testing.dart` trae `InMemoryJobStore`, `FakeJobTransport`, `FakeClock`, `FakeSession`, `FakeConnectivity`, `InMemoryProgress`, `InMemoryTriggers` y `runJobStoreContract` (el contrato que tiene que pasar todo almacén; lo corren el almacén en memoria y `HiveJobStore`). Los tests del motor usan `EngineRig` (`packages/sync_engine/test/engine/rig.dart`): el puerto de disparos entrega en el turno siguiente (`rig.fire` antes de mover el `FakeClock`; `rig.advance` mueve el reloj y deja correr los temporizadores).
- **De la app**: `test/infra/sync/jobs/report_test_support.dart` (borradores y fotos sin Hive), `test/data/catalog/catalog_sync_rig.dart` (servidor de catálogos falso), `test/presentation/features/sync/fake_sync_engine.dart` (`SyncRig`, `FlakyJobStore`), `test/data/services/exporter_queue_support.dart` (cola falsa del exportador).
- **Hive**: carpeta temporal por test + `Hive.init`; `registerHiveAdapters()` es idempotente. **En `testWidgets` el disco real de Hive no avanza con el reloj falso** (el test se cuelga): usar un `Box` en memoria para el widget y Hive real fuera de `testWidgets`. Un box dañado se prueba escribiendo basura al archivo y comprobando que `openBoxPreservingCorrupt` lo aparta sin borrarlo.
- **Casos de «el `ServiceLocator` no se arma en test»**: se prueban con **guardas por texto fuente** (leer el archivo `.dart` y comprobar que cierta línea está o no está: p. ej. que nadie nombra la cola vieja). Ver `test/infra/sync/jobs/cambio_de_via_*_test.dart` y `test/infra/sync/sin_cola_vieja_test.dart`.
- **Reloj**: todo lo que depende del tiempo recibe un `now` o un `SyncClock` inyectable; nunca `DateTime.now()` en un test que avance el tiempo.
- **Widgets**: usar `scrollUntilVisible` (no arrastres fijos) en listas largas; no llamar `group` a un helper (pisa el de `flutter_test`); la caché de fotos (`flutter_cache_manager`) y `path_provider` necesitan sus dobles (`test/presentation/features/reports/photo_loader_fakes.dart`).
- **Texto grande**: la regla del repo para una vista es probar también el texto al 200 %, doble toque, falla a mitad de la acción, volver atrás y reentrar, y datos límite (ver los QA en `test/qa/`).

---

## 4. Qué se prueba en cada capa

| Capa | Qué | Dónde |
|---|---|---|
| Dominio | Entidades, `Result`, `TaskSchedulingService`, `PhotoCaptureService` | `test/domain/` |
| Casos de uso | Orquestación con repositorios falsos (`Result`, no excepciones) | `test/application/usecases/` |
| Datos | Repositorios (`JobQueueRepository`, `QueuedVisitaRepository`, catálogos), mapeos, exportadores, servicios de borradores | `test/data/` |
| Almacén local | Boxes, apertura que nunca borra, migración Hive 2 → hive_ce, avisos | `test/infra/storage/` |
| **Sincronización** | Adaptadores (RPC, `sign-upload`, `PUT`, sesión, conectividad), enqueuers, reconciliador, limpieza, runtime, servicio en primer plano, prórroga iOS, medición | `test/infra/sync/` |
| **Motor** | Ciclo, reintentos, dependencias, dueño, carriles, 429, sesión, reloj, caos con semilla | `packages/sync_engine/test/` |
| Presentación | Viewmodels y widgets de cada feature, incluida «Sincronización» | `test/presentation/` |
| QA | Casos límite por vista | `test/qa/` |

Reglas del motor que tienen test propio y no se aflojan: **sin máximo de intentos**, un ciclo a la vez, nada hecho que el servidor no tenga, nada enviado a nombre de otro usuario, lo `inválido` visible. El **caos** (`caos_test.dart`) corre 120 semillas de 60 operaciones al azar (red que va y viene, respuestas perdidas, 429, 401, reloj retrocedido, cambio de usuario, app muerta a mitad de un envío) y comprueba las invariantes; si falla, el mensaje trae la semilla.

---

## 5. Fuera del check

- **`test/integration/*`**: necesitan `supabase start` y un usuario de debug; no corren en `check.sh` ni en CI (`test/integration/README.md`). Los tests de la cola vieja que había ahí se borraron con ella ([`sin-cola-vieja.md`](sin-cola-vieja.md)).
- **Pruebas en dispositivo**: ningún test automático cubre el sistema operativo real (segundo plano de iOS y Android, fabricantes agresivos con la batería, cambio de Wi-Fi a datos a mitad de una foto). Están listadas, **pendientes**, al final de [`cambio-de-via-reportes.md`](cambio-de-via-reportes.md) y deben hacerse antes de publicar. Swift no compila en Linux: lo nativo de iOS se prueba a mano.

---

## 6. Carril de contrato (`bin/contrato.sh`)

Corre `test/contrato/` contra Postgres de Supabase y PostgREST **reales**, con las migraciones de `origin/develop` de `backend-supabase` (o `CONTRATO_BACKEND_REF` / `CONTRATO_BACKEND_REPO`). Se corre en el host, con la cola de la PC (`docker-slot.sh <carril> -- bash bin/contrato.sh`), con un `compose.contrato.yml` aparte y sin credenciales reales (el secreto JWT y la clave de la base se generan en cada corrida; la base solo vive en la red de compose). No corre en `check.sh` ni en CI. Sirve para comprobar el contrato del servidor (`docs/contrato-sync.md` de `docs-organizacion`) con el cliente real.

---

## 7. Cobertura y análisis

- El análisis estático es parte del check (`flutter analyze lib test`); las reglas y el baseline están en [`lint-baseline.md`](lint-baseline.md). Un `print`, un `Future` suelto en una función `async`, un `const` omitido o un retorno sin tipo cortan el check.
- `test/estructura/limites_de_codigo_test.dart` falla si un archivo de `lib/presentation` pasa de 600 líneas o hay un `catch` vacío sin comentario.
- No hay una puerta de cobertura mínima configurada en el check ni en CI.
