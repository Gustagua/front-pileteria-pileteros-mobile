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

### Web (Cloudflare Pages via GitHub Actions)

| App | Tag | Ejemplo |
|-----|-----|---------|
| GPG Web | `deploy/web/gpg-web@<versión>` | `deploy/web/gpg-web@1.0.0` |
| GSG Web | `deploy/web/gsg-web@<versión>` | `deploy/web/gsg-web@0.1.0` |
| GWG Web | `deploy/web/gwg-web@<versión>` | `deploy/web/gwg-web@0.1.0` |
| Clientes | `deploy/web/clientes@<versión>` | `deploy/web/clientes@0.1.0` |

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

- `CLOUDFLARE_API_TOKEN` - Token de API de Cloudflare
- `CLOUDFLARE_ACCOUNT_ID` - ID de cuenta de Cloudflare
- `SUPABASE_URL_PROD` - URL de Supabase producción
- `SUPABASE_ANON_KEY_PROD` - Anon key de Supabase producción
- `SUPABASE_PUBLISHABLE_KEY_PROD` - Publishable key de Supabase producción

### Codemagic (Mobile)

- Variable group `Supabase` con las keys de Supabase
- `GCLOUD_SERVICE_ACCOUNT_CREDENTIALS` - Credenciales de Google Play (Android)
- App Store Connect integration `CodemagicApiKeyV2` (iOS)
