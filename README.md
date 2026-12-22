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
- `lib-core` y `lib-ui` se bajan por git (tag) desde la copia local de Forgejo, montada de solo lectura desde `/datos/gustagua-libs` (otra ruta: variable `GUSTAGUA_LIBS`). `pub get` sigue necesitando red para los paquetes de pub.dev.
- Dónde se resuelven las libs y cómo subir su versión: ver «Libs compartidas» más abajo.
- CI de PR: `.forgejo/workflows/ci.yml` (Forgejo Actions) corre `./bin/check.sh` en la imagen de Flutter 3.35.7 en cada PR a `develop`, `staging` y `production`. Contexto de status: `ci / check (pull_request)`. Si cambia la versión de Flutter, cambiarla también en `dockerfile.dev` y en el workflow.
- Skills de dominio en `.claude/skills/` (procedencia en `.claude/skills/PROCEDENCIA.md`).

### Libs compartidas: de dónde se resuelven

`gustagua_core` y `gustagua_ui` se declaran en `pubspec.yaml` con `url: https://github.com/Gustagua/lib-*.git` y `ref: vX.Y.Z`. La URL **se queda en GitHub** en `pubspec.yaml` y `pubspec.lock`, y en desarrollo y CI git la reescribe a la copia local de Forgejo (`insteadOf` del `gitconfig` de `/gustagua-libs`, que activa `GIT_CONFIG_SYSTEM` en `compose.dev.yml` y en `ci.yml`). Esa copia la mantiene infra al día con la forja. GitHub se actualiza recién al pasar a producción; es de solo lectura y nadie empuja a mano.

El orden para subir una lib es:

1. Mergear el cambio en la lib (en la forja) y crear el tag `vX.Y.Z` (`lib-core` primero, después `lib-ui`).
2. Subir el `ref` en `pubspec.yaml`, correr `flutter pub get` en Docker (actualiza `pubspec.lock`: `resolved-ref` es el SHA del tag) y commitear ambos archivos.
3. Los releases de Codemagic compilan contra GitHub: antes de un release, el tag tiene que estar allá (`git ls-remote --tags https://github.com/Gustagua/lib-core.git vX.Y.Z`, desde el host).

### Tests fuera del check

`bin/check.sh` excluye `test/integration/*` (necesitan un Supabase real o local) y `test/contrato/*` (corren aparte, contra el backend; ver abajo). Todo lo demás corre en el check y en el CI de PR.

### Carril de contrato (la app contra el backend)

`test/contrato/` corre código de la app contra el backend real: Postgres de Supabase con las migraciones de `backend-supabase` más PostgREST, la API REST que usa `supabase_flutter`. Hoy cubre la versión mínima obligatoria (`public.app_versions`). Las pruebas de contrato de la cola de reportes vieja se retiraron junto con ella (SYNC-40, mobile#44); el contrato del motor nuevo contra el servidor es trabajo aparte.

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
