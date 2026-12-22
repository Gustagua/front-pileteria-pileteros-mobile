# Versión mínima obligatoria (SYNC-42, mobile#43)

Decisión de Cristian (18/12/2026, «Vers. mínima»): la app exige una versión mínima y, si la instalada es
menor, muestra «Actualizá la app» y no deja seguir. La mínima se sube **solo cuando ya nadie usa la
versión vieja** (con eso se pueden retirar las funciones viejas del servidor, backend-supabase#43).

## Cómo funciona

- Fuente: `public.app_versions`, una fila por `(app_code, platform)`. La app lee la de `gpg` y su
  plataforma (`android` o `ios`) y usa dos columnas: `min_version` y `update_url`.
  `force_update`, `grace_period_hours`, `latest_version` y `changelog` **no se leen**: la regla es solo
  «instalada < mínima».
- Versión instalada: `package_info_plus` (`2.1.5` de `2.1.5+3`; la compilación no cuenta).
- Comparador: `lib/domain/services/app_version.dart` (`AppVersion`, semver: números como números,
  un prelanzamiento es menor que la versión final). Una versión que no se puede leer **no bloquea**.
- Puerta: `lib/infra/app_version/app_version_gate.dart` (`AppVersionGate`, en el `ServiceLocator` como
  `appVersionGate`). Lectura: `supabase_version_requirement_source.dart` (timeout 10 s).
- Pantalla: `lib/presentation/features/app_update/` (`UpdateRequiredScreen` y `AppUpdateGuard`). La guarda
  va en el `builder` de `MaterialApp`, por encima de todo (también de pantallas ya abiertas). La app de
  abajo queda montada pero oculta y sin foco: no se pierde nada de lo que estaba abierto.
- «Actualizar» abre `update_url` (solo `https` con host; cualquier otra cosa se descarta) con
  `url_launcher`. Sin enlace válido, la pantalla dice que busquen GPGustagua en la tienda.

## Cuándo se consulta

1. Al abrir la app con la sesión iniciada (después del splash).
2. Al iniciar sesión.
3. Al volver de segundo plano, como máximo una vez por hora (una app que queda días abierta también se entera).

Las lecturas no frenan el arranque: la app se ve mientras se consulta y la pantalla aparece si hace falta.

## Cuándo NO bloquea

- Sin red, servidor caído, timeout o cualquier error de lectura (aviso `warn` en el log; no se bloquea).
- Sin fila para la plataforma, `min_version` ilegible o versión instalada ilegible.
- Versión igual o mayor a la mínima.
- Si ya estaba bloqueada y la lectura siguiente falla por red, **sigue bloqueada**; se desbloquea solo
  cuando una lectura válida dice que la mínima bajó.

## Límites conocidos

- La tabla se lee con la sesión (`authenticated`; `anon` no tiene acceso desde G-11). Con la sesión cerrada
  (pantalla de login) no hay consulta: una versión vieja se bloquea al iniciar sesión.
- Mientras la pantalla está puesta, la cola de envío sigue su curso (los reportes y fotos ya guardados
  salen igual): bloquear el uso no debe retener datos del piletero.

## Para subir la mínima (lo hace Cristian)

```sql
UPDATE public.app_versions
SET min_version = '2.2.0', update_url = 'https://play.google.com/store/apps/details?id=…'
WHERE app_code = 'gpg' AND platform = 'android';
```

Solo cuando ya nadie use una versión menor.

## Pruebas

- Unitarias: `test/domain/services/app_version_test.dart`, `test/infra/app_version/`.
- Widget: `test/presentation/features/app_update/app_update_test.dart` (doble toque, falla al abrir la tienda,
  texto al 200 %, estado de lo de abajo conservado).
- Contrato (fuera de `check.sh`): `bash bin/contrato.sh test/contrato/version_minima_test.dart` lee la
  tabla real con PostgREST (con sesión sí, `anon` no).
