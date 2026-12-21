# front-pileteria-pileteros-mobile

App móvil offline-first de los pileteros: reportes de visitas en campo, mediciones y sincronización

**Estado: migrado desde el monorepo `gustagua`** — repo creado según la nomenclatura de [ADR-001](https://github.com/Gustagua/docs-organizacion/blob/main/docs/decisiones/ADR-001-multi-repo-capa-usuario-plataforma.md); el código y su historial vienen del monorepo original.

## Contexto

Parte del sistema [Gustagua](https://github.com/Gustagua). La arquitectura, los flujos y las decisiones viven en la [documentación de la organización](https://github.com/Gustagua/docs-organizacion).

- Antes: `apps/pileteria/gpg-mobile` (GPG Mobile). Documentación de la app en [`docs/`](./docs/README.md).
- Build y publicación en tiendas con Codemagic (`codemagic.yaml`, tags `deploy/mobile/gpg-ios@*`).
- Stack: Flutter (Android/iOS), Hive, Supabase vía [`lib-core`](https://github.com/Gustagua/lib-core) y [`lib-ui`](https://github.com/Gustagua/lib-ui).

## Offline-first: la cola de sincronización no pierde datos

Esta app habla **directo con Supabase** a través de [`lib-core`](https://github.com/Gustagua/lib-core) mientras no exista su BFF ([ADR-002](https://github.com/Gustagua/docs-organizacion/blob/main/docs/decisiones/ADR-002-bff-por-aplicacion-diferido.md)). La autoridad de permisos es la **RLS del backend**, nunca la app: ocultar un botón no es una regla de acceso. En el cliente solo van la URL y la clave `anon`/publishable, inyectadas con `--dart-define`; **nunca una `service_role`** ni ningún secreto. Un reporte creado sin conexión **no puede perderse** ni duplicarse al sincronizar: pasa siempre por la cola (draft → queue → upload, ver [`docs/pipeline-reportes.md`](./docs/pipeline-reportes.md)). Los archivos `google-services.json` y `GoogleService-Info.plist` son configuración de Firebase del cliente; las claves de firma (keystore, certificados) **no** se versionan.

## Desarrollo (Docker)

Todo corre en Docker; no hace falta Flutter en el host.

```sh
docker compose -f compose.dev.yml build                                  # solo si cambia dockerfile.dev
docker compose -p mi-agente -f compose.dev.yml run --rm flutter ./bin/check.sh   # pub get + analyze + tests
docker compose -p mi-agente -f compose.dev.yml run --rm flutter flutter test
```

- Flutter **3.35.7**, una sola versión para todo: fuente `.flutter-version`, y la misma en `dockerfile.dev`, `codemagic.yaml` (con Xcode 26.2) y `pubspec.yaml`; `bin/check.sh` falla si dejan de coincidir. Al subir de versión se cambian los cuatro a la vez. Está fijado en `dockerfile.dev` (imagen `front-pileteria-pileteros-mobile-dev:latest`, una por repo; `-p` propio aísla contenedores y salidas de build).
- Las cachés de descarga (pub, Gradle) están en volúmenes con nombre; `build/` va en un volumen aislado por proyecto.
- `lib-core` y `lib-ui` se bajan por git (tag), así que hace falta red en `pub get`.
- Dónde se resuelven las libs y cómo subir su versión: ver «Libs compartidas» más abajo.
- CI de PR: `.forgejo/workflows/ci.yml` (Forgejo Actions) corre `./bin/check.sh` en la imagen de Flutter 3.35.7 en cada PR a `develop`, `staging` y `production`. Contexto de status: `ci / check (pull_request)`. Si cambia la versión de Flutter, cambiarla también en `dockerfile.dev` y en el workflow.
- Skills de dominio en `.claude/skills/` (procedencia en `.claude/skills/PROCEDENCIA.md`).

### Libs compartidas: de dónde se resuelven

`gustagua_core` y `gustagua_ui` se declaran en `pubspec.yaml` con `url: https://github.com/Gustagua/lib-*.git` y `ref: vX.Y.Z`. La URL **se queda en GitHub** a propósito: es la única que ven todos los consumidores (Docker local, CI de Forgejo, Codemagic y Actions); la forja corre en `localhost` y esos pipelines no la alcanzan. Apuntarla a la forja es una decisión de Cristian y un cambio coordinado en todas las apps.

Los tags `vX.Y.Z` de las libs **se envían a GitHub en el momento** (no con el espejo semanal; lo arma infra). GitHub es de solo lectura: nadie empuja a mano. El orden para subir una lib es:

1. Mergear el cambio en la lib (en la forja) y crear el tag `vX.Y.Z` (`lib-core` primero, después `lib-ui`).
2. **Esperar a que el tag esté en GitHub**: `git ls-remote --tags https://github.com/Gustagua/lib-core.git vX.Y.Z`. Si todavía no está, pedirle a infra el envío antes de seguir.
3. Recién entonces subir el `ref` en `pubspec.yaml`, correr `flutter pub get` en Docker (actualiza `pubspec.lock`: `resolved-ref` es el SHA del tag) y commitear ambos archivos. Con un `ref` que no está en GitHub, `pub get` falla en Docker, CI y deploy.

### Deuda conocida de tests

`bin/check.sh` excluye, con comentario, `test/integration/*` (necesitan Supabase; la cola de reportes se prueba contra el backend en `test/contrato/`) y cinco tests unitarios que **no compilan** contra el código actual (mocks desactualizados). El resto (297 tests) corre y pasa. Arreglar esos cinco y sacarlos de la lista es trabajo pendiente.

### Carril de contrato (cola de reportes contra el backend)

`test/contrato/` corre el procesador **real** de la cola de reportes (`ReportProcessor`) contra el backend real: Postgres de Supabase con las migraciones de `backend-supabase` más PostgREST, la API REST que usa `supabase_flutter`. Cubre que un reporte con mediciones, tarea, ítem e imagen entra, que el reenvío con el mismo `client_local_id` es idempotente, y deja registrado qué hace hoy la cola cuando el servidor rechaza (`success=false`: host de imagen no permitido o piscina ajena). El almacenamiento de fotos (R2) se reemplaza por un doble.

```bash
bash bin/contrato.sh                                   # migraciones de origin/develop de backend-supabase
CONTRATO_BACKEND_REF=origin/<rama> bash bin/contrato.sh   # contra otra rama del backend
CONTRATO_BACKEND_REPO=/ruta/a/backend-supabase bash bin/contrato.sh
# con la cola de la PC: docker-slot.sh <carril> -- bash bin/contrato.sh
```

- Corre en el host y levanta `compose.contrato.yml` junto con `compose.dev.yml` (imágenes: la de Supabase Postgres, `postgrest/postgrest` y la de desarrollo). No usa `--build` ni toca las cachés compartidas.
- Sin credenciales en el repo: el secreto JWT y la clave de la base se generan en cada corrida; los usuarios y datos de prueba son `test/contrato/fixtures.sql`.
- `test/contrato/config-servidor.sql` iguala dos cosas del servidor de prueba con el real: el host de imágenes permitido y `auth.uid()` leyendo los claims de PostgREST.
- **No forma parte de `bin/check.sh` ni del CI de PR**: necesita el repo de backend. Cuándo y cómo correrlo en CI es una decisión aparte.

## Licencia

Uso propio — todos los derechos reservados. Ver [LICENSE](./LICENSE).
