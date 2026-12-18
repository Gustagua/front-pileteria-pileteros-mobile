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

## Licencia

Uso propio — todos los derechos reservados. Ver [LICENSE](./LICENSE).
