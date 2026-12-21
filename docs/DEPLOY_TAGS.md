# Tags de Deploy - Gustagua

Convención de tags de git para disparar deploys automáticos en cada plataforma.

## Formato general

```
deploy/<plataforma>/<app>@<versión>
```

## Apps

| App | Identificador | Plataformas |
|-----|---------------|-------------|
| GPG Mobile (Piletería) | `gpg` | Android, iOS |
| GPG Web (Piletería) | `gpg-web` | Web (Cloudflare Pages) |
| GSG Web (Stock) | `gsg-web` | Web (Cloudflare Pages) |
| GWG Web (Trabajos) | `gwg-web` | Web (Cloudflare Pages) |
| Clientes Web | `clientes` | Web (Cloudflare Pages) |

## Tags por plataforma

### Web (Cloudflare Pages via GitHub Actions + rama deploy)

GitHub Actions buildea Flutter Web y pushea el output a una rama `deploy/<app>`.
Cloudflare Pages está linkeado a esa rama y sirve los archivos estáticos.

| App | Tag | Rama deploy en CF Pages |
|-----|-----|------------------------|
| GPG Web | `deploy/web/gpg-web@<versión>` | `deploy/gpg-web` |
| GSG Web | `deploy/web/gsg-web@<versión>` | `deploy/gsg-web` |
| GWG Web | `deploy/web/gwg-web@<versión>` | `deploy/gwg-web` |
| Clientes | `deploy/web/clientes@<versión>` | `deploy/clientes-web` |

### Android (Codemagic → Google Play Internal)

| App | Tag | Ejemplo |
|-----|-----|---------|
| GPG Mobile | `deploy/mobile/gpg-android@<versión>` | `deploy/mobile/gpg-android@2.0.3` |

### iOS (Codemagic → TestFlight)

| App | Tag | Ejemplo |
|-----|-----|---------|
| GPG Mobile | `deploy/mobile/gpg-ios@<versión>` | `deploy/mobile/gpg-ios@2.0.3` |

### App tags (versión de la app, sin deploy)

Para marcar una versión de la app sin disparar deploy:

| App | Tag | Ejemplo |
|-----|-----|---------|
| GPG Mobile | `gpg@<versión>` | `gpg@2.0.3` |
| GPG Web | `gpg-web@<versión>` | `gpg-web@1.0.0` |
| GSG Web | `gsg-web@<versión>` | `gsg-web@0.1.0` |
| GWG Web | `gwg-web@<versión>` | `gwg-web@0.1.0` |
| Clientes | `clientes@<versión>` | `clientes@0.1.0` |

## Cómo hacer un deploy

### 1. Deploy Web (cualquier app web)

```bash
# Ejemplo: deploy de GPG Web versión 1.2.0
git tag deploy/web/gpg-web@1.2.0
git push origin deploy/web/gpg-web@1.2.0
```

### 2. Deploy Android (GPG Mobile)

```bash
git tag deploy/mobile/gpg-android@2.0.4
git push origin deploy/mobile/gpg-android@2.0.4
```

### 3. Deploy iOS (GPG Mobile)

```bash
git tag deploy/mobile/gpg-ios@2.0.4
git push origin deploy/mobile/gpg-ios@2.0.4
```

### 4. Deploy Android + iOS simultáneo

```bash
git tag deploy/mobile/gpg-android@2.0.4
git tag deploy/mobile/gpg-ios@2.0.4
git push origin deploy/mobile/gpg-android@2.0.4 deploy/mobile/gpg-ios@2.0.4
```

### 5. Marcar versión sin deploy

```bash
git tag gpg@2.0.4
git push origin gpg@2.0.4
```

## Pipelines

| Plataforma | CI/CD | Config |
|------------|-------|--------|
| Web | GitHub Actions | `.github/workflows/deploy-web.yml` |
| iOS | Codemagic | `codemagic.yaml` → `gpg_mobile_ios_release` |
| Android | Codemagic | `codemagic.yaml` → `gpg_mobile_android_release` |

## Secrets necesarios

### GitHub Actions (Web)

- `SUPABASE_URL_PROD` - URL de Supabase producción
- `SUPABASE_ANON_KEY_PROD` - Anon key de Supabase producción
- `SUPABASE_PUBLISHABLE_KEY_PROD` - Publishable key de Supabase producción

> No se necesitan tokens de Cloudflare. GH Actions pushea a una rama deploy
> y Cloudflare Pages está configurado para servir esa rama.

### Codemagic (Mobile)

- Variable group `Supabase` con las keys de Supabase y, opcional, `SENTRY_DSN` (reporte de errores; sin él la app no reporta y no falla)
- `GCLOUD_SERVICE_ACCOUNT_CREDENTIALS` - Credenciales de Google Play (Android)
- App Store Connect integration `CodemagicApiKeyV2` (iOS)

## Setup de Cloudflare Pages

Para cada app web, crear un proyecto en Cloudflare Pages:

1. Ir a Cloudflare Dashboard → Pages → Create a project → Connect to Git
2. Seleccionar el repo `gustagua`
3. Configurar:
   - **Production branch**: `deploy/<app>` (ej. `deploy/gpg-web`)
   - **Build command**: _(dejar vacío, GH Actions ya buildea)_
   - **Build output directory**: `/`
4. Deploy settings → **No auto-deploy** en ramas que no sean la de deploy

| Proyecto CF Pages | Production branch |
|-------------------|-------------------|
| `gpg-web` | `deploy/gpg-web` |
| `gsg-web` | `deploy/gsg-web` |
| `gwg-web` | `deploy/gwg-web` |
| `clientes-web` | `deploy/clientes-web` |
