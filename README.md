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
- CI de PR: `.forgejo/workflows/ci.yml` (Forgejo Actions) corre `./bin/check.sh` en la imagen de Flutter 3.35.7 en cada PR a `develop`, `staging` y `production`. Contexto de status: `ci / check (pull_request)`. Si cambia la versión de Flutter, cambiarla también en `dockerfile.dev` y en el workflow.
- Skills de dominio en `.claude/skills/` (procedencia en `.claude/skills/PROCEDENCIA.md`).

### Deuda conocida de tests

`bin/check.sh` excluye, con comentario, `test/integration/*` (necesitan Supabase) y cinco tests unitarios que **no compilan** contra el código actual (mocks desactualizados). El resto (297 tests) corre y pasa. Arreglar esos cinco y sacarlos de la lista es trabajo pendiente.

## Licencia

Uso propio — todos los derechos reservados. Ver [LICENSE](./LICENSE).
