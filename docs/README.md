# GPG Mobile - Gestor Piletería

App móvil **offline-first** para pileteros en campo.

## Overview

| Aspecto | Detalle |
|---------|---------|
| Plataforma | Android e iOS (Flutter 3.35.7) |
| Usuarios | Pileteros en campo (y, dentro de la app, supervisores para las notificaciones y las visitas activas) |
| Modo | Offline-first: trabaja sin red y sube cuando hay |
| Repo | `front-pileteria-pileteros-mobile` (antes `apps/pileteria/gpg-mobile` del monorepo) |

## Características clave

- Funciona sin conexión: borradores, catálogos y reportes se guardan en el teléfono.
- **Una sola cola de envío** para reportes, fotos, productos agregados y visitas: la corre un motor propio (`packages/sync_engine`) **con la app abierta**; no hay tareas de fondo del sistema (ADR-005 de `docs-organizacion`).
- Sincronización automática al abrir la app, volver a ella, recuperar la red, iniciar sesión o encolar algo; «Sincronizar ahora» a mano.
- Reintentos con espera creciente (15 s a 5 min) y **sin máximo de intentos**: nada se da por perdido; lo que el servidor rechaza queda visible, con «Reintentar» y «Descartar».
- La subida se ve: pantalla «Sincronización», indicador en Home, notificación de progreso en Android y aviso en iOS.
- Nada se borra del teléfono hasta que el servidor lo confirma; cada trabajo tiene dueño y nunca sale a nombre de otro usuario.
- Catálogos cacheados localmente y actualizados con el cursor del servidor.
- Fotos a calidad plena, subidas por `sign-upload` a R2 detrás de Supabase (la app no conoce R2).
- Temas adaptativos (sol intenso, noche).
- Autenticación con Supabase Auth. **La sesión (access y refresh token, que el SDK guarda en `SharedPreferences`) y los datos locales (Hive) no se cifran**: ver [`offline-storage.md`](offline-storage.md) §3.

---

## Documentación

### Base

| Documento | Descripción |
|-----------|-------------|
| [Arquitectura](arquitectura.md) | Capas, estructura de carpetas, motor de sincronización |
| [Requisitos](requisitos.md) | RF, RNF, backlog |
| [Testing](testing.md) | Cómo se corre, estructura, dobles, qué queda fuera del check |
| [Observabilidad](observabilidad.md) | Logs, Sentry, medición de la sincronización, runbook |
| [Lint (baseline)](lint-baseline.md) | Reglas de análisis y deuda conocida |

### Almacenamiento local

| Documento | Descripción |
|-----------|-------------|
| [Offline Storage](offline-storage.md) | Boxes de Hive, fotos, qué se cifra y qué no |
| [Schema Local](schema-local.md) | Modelos de Hive, `typeId`, claves |
| [Almacén de trabajos](almacen-hive.md) | La cola persistente del motor (`HiveJobStore`) |
| [Migración a hive_ce](migracion-hive-ce.md) | De Hive 2 a `hive_ce` |
| [Borradores con dueño](borradores-con-dueno.md) | Cada borrador es de quien lo creó |

### Sincronización (motor y cambio de vía)

| Documento | Descripción |
|-----------|-------------|
| [Pipeline de Reportes](pipeline-reportes.md) | Borrador → cola → ciclo → servidor → limpieza |
| [Sistema de subida](upload-system.md) | Cómo sube el motor: disparadores, carriles, fotos, qué ve el piletero |
| [Sistema de reintentos](retry-system.md) | Clasificación, esperas, 429, idempotencia |
| [Arquitectura del motor](queue-architecture.md) | `SyncJob`, puertos, adaptadores, cómo agregar un tipo de trabajo |
| [Cableado del motor](cableado-del-motor.md) | Quién dispara un ciclo y cómo arranca |
| [Subidor de fotos](subidor-de-fotos.md) | Firmar, `PUT`, confirmar |
| [Fotos y R2](cloudflare-r2.md) | Qué hace el teléfono con `sign-upload` (R2 es del servidor) |
| [Limpieza de fotos](limpieza-de-fotos.md) | Cuándo se borra un archivo del teléfono |
| [Cambio de vía: reportes](cambio-de-via-reportes.md) · [productos](cambio-de-via-productos.md) · [visitas](cambio-de-via-visitas.md) | Cómo pasó cada tipo de dato al motor |
| [Sin cola vieja](sin-cola-vieja.md) | Qué se retiró (Workmanager, colas modulares) |
| [Bajada de catálogos](bajada-de-catalogos.md) · [Delta Sync](delta-sync.md) | Cursor del servidor, bajas, «forzar», cambio de usuario |
| [Pantalla «Sincronización»](pantalla-sincronizacion.md) | Lo que ve y puede hacer el piletero |
| [Fotos solo con Wi-Fi](fotos-solo-wifi.md) | La preferencia y cómo la respeta el motor |
| [Servicio en primer plano (Android)](servicio-primer-plano-android.md) · [Prórroga iOS](prorroga-ios.md) | Subir al salir de la app |
| [Cierre de sesión](cierre-de-sesion.md) | No se cierra con pendientes |
| [Arquitectura de colas modular (histórico)](arquitectura-colas-modular.md) | RFC superado por ADR-005 |

### Funcionalidades

| Documento | Descripción |
|-----------|-------------|
| [Visitas a hoteles](feature-visitas-hotel.md) | Entrada y salida, `visita_id`, `registrar_ingreso` |
| [Salida con borradores](salida-con-borradores.md) | El aviso «Salida con pendientes» |
| [Notificaciones en la app](notifications-inapp.md) | Notificaciones locales, push y vista de supervisor |
| [Frecuencia de tareas](frecuencia-de-tareas.md) | Cuándo vence una tarea |
| [Versión mínima obligatoria](version-minima-obligatoria.md) | Bloqueo por versión |

### Build y publicación

| Documento | Descripción |
|-----------|-------------|
| [Release Codemagic + Stores](release-codemagic-stores.md) | Build y publicación en App Store / Play Store |
| [Paso a paso Play / App Store](PASO_A_PASO_PLAY_APPLE.md) | Primera publicación |
| [Tags de deploy](DEPLOY_TAGS.md) | `deploy/mobile/gpg-android@*`, `gpg-ios@*` |
| [Análisis de deploy iOS](ios-deployment-analysis.md) | Pantalla negra al iniciar (marzo) y estado de hoy |

---

## Requisitos funcionales (resumen)

| ID | Descripción | Estado |
|----|-------------|--------|
| RF1 | Crear y subir reportes con imágenes (offline → sync) | ✅ |
| RF2 | Borradores rellenables gradualmente | ✅ |
| RF3 | Cache de catálogos (cuentas, piscinas, productos, tareas) | ✅ |
| RF4 | Autenticación Supabase Auth | ✅ |
| RF5 | Listados de reportes siempre remotos (no cache) | ✅ |

## Requisitos no funcionales (resumen)

| ID | Descripción | Umbral |
|----|-------------|--------|
| RNF1 | Offline-first para creación y catálogos | 100% funcional |
| RNF2 | Sync resiliente e idempotente | Reintentos sin máximo, espera 15 s a 5 min |
| RNF3 | Minimizar consultas Supabase (plan gratuito) | Bajada por cursor, un ciclo a la vez |
| RNF4 | Arranque rápido | p95 < 3000 ms (meta, no se mide automáticamente) |
| RNF5 | UX extremadamente simple | < 5 taps para crear reporte |

---

## Quick start (desarrollo)

Todo corre en Docker; no hace falta Flutter en el host (ver el `README.md` de la raíz del repo).

```bash
# el check completo: pub get + análisis + tests (los de la app y los del motor)
docker compose -f compose.dev.yml run --rm flutter ./bin/check.sh

# solo unos tests
docker compose -f compose.dev.yml run --rm flutter flutter test test/infra/sync/jobs/
```

## Dependencias clave

- `gustagua_core` - Cliente Supabase, modelos base (por git, con tag)
- `gustagua_ui` - Design System (por git, con tag)
- `sync_engine` - El motor de sincronización (paquete local `packages/sync_engine`, Dart puro)
- `hive_ce` y `hive_ce_flutter` - Persistencia local (sucesor mantenido de Hive 2; ver [`migracion-hive-ce.md`](migracion-hive-ce.md))
- `connectivity_plus` - Detección de red
- `flutter_secure_storage` - Sesión (access y refresh token) y datos de desbloqueo local
- `sentry_flutter` - Reporte de errores (con DSN por `--dart-define`; sin DSN no reporta)
