# Paso a paso: subir GPG Mobile a Play Store y App Store (con Codemagic)

Este documento es la guía ejecutable para publicar en:

- Google Play Store
- Apple App Store (vía TestFlight)

Proyecto objetivo:

- Android package: com.gustagua.gpg
- iOS bundle id: com.gustagua.gpg.gpgMobile

Configuración CI:

- [codemagic.yaml](../codemagic.yaml)

## 1) Preparación inicial

## 1.1 Cuentas y apps creadas

1. Verificar cuenta Google Play Developer activa.
2. Verificar cuenta Apple Developer activa.
3. Crear app en Play Console con package name com.gustagua.gpg.
4. Crear app en App Store Connect con bundle id com.gustagua.gpg.gpgMobile.

## 1.2 Credenciales necesarias

Google Play:

1. Crear Service Account en Google Cloud.
2. Vincular Service Account en Play Console.
3. Descargar JSON de credenciales.

Apple:

1. Crear API Key en App Store Connect.
2. Guardar Issuer ID, Key ID y archivo .p8.

Android firma:

1. Tener upload keystore .jks definitivo.
2. Confirmar key alias y contraseñas.
3. Convertir .jks a base64 para usarlo como secreto en Codemagic.

PowerShell:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks"))
```

## 2) Configurar Codemagic

1. Conectar el repositorio en Codemagic.
2. Seleccionar configuración por YAML.
3. Confirmar que detecta [codemagic.yaml](../codemagic.yaml).

Workflows disponibles:

1. gpg_mobile_android_release
2. gpg_mobile_ios_release

## 3) Variables y secretos en Codemagic

## 3.1 Grupo gpg_mobile_shared

Cargar como Secret text:

1. SUPABASE_URL_STAGING
2. SUPABASE_ANON_KEY_STAGING
3. SUPABASE_PUBLISHABLE_KEY_STAGING
4. SUPABASE_URL_PROD
5. SUPABASE_ANON_KEY_PROD
6. SUPABASE_PUBLISHABLE_KEY_PROD

## 3.2 Grupo gpg_mobile_android

Cargar como Secret text:

1. CM_KEYSTORE_BASE64
2. CM_KEYSTORE_PASSWORD
3. CM_KEY_ALIAS
4. CM_KEY_PASSWORD
5. GCLOUD_SERVICE_ACCOUNT_CREDENTIALS

Nota:

- GCLOUD_SERVICE_ACCOUNT_CREDENTIALS debe ser el JSON completo (texto) de la Service Account.

## 3.3 Grupo gpg_mobile_ios

1. Ir a Teams > Integrations > App Store Connect en Codemagic.
2. Cargar Issuer ID, Key ID y .p8.
3. Guardar integración con nombre codemagic.

## 4) Build y subida a Google Play

1. Ejecutar workflow gpg_mobile_android_release.
2. Esperar build exitoso.
3. Validar artefacto .aab.
4. Verificar que se publique en track Internal (draft) en Play Console.
5. Revisar versión/code en Play Console.
6. Promover a closed/open/production cuando corresponda.

## 5) Build y subida a Apple

1. Ejecutar workflow gpg_mobile_ios_release.
2. Esperar pasos de signing automáticos exitosos.
3. Validar artefacto .ipa.
4. Confirmar carga en TestFlight.
5. Asignar testers internos.
6. Validar smoke tests.
7. Enviar a App Review para publicación en App Store.

## 6) Checklist de release (cada versión)

1. Actualizar versión en [apps/pileteria/gpg-mobile/pubspec.yaml](../apps/pileteria/gpg-mobile/pubspec.yaml#L3) con formato x.y.z+n.
2. Confirmar changelog interno.
3. Correr pruebas mínimas locales.
4. Merge a main.
5. Ejecutar Android workflow.
6. Ejecutar iOS workflow.
7. Validar en Internal y TestFlight.
8. Promover a producción en ambas stores.

## 7) Errores comunes

## 7.1 Android signing

Error típico:

- Keystore was tampered with, or password incorrect

Validar:

1. Base64 correcto.
2. Alias correcto.
3. Passwords correctas.

## 7.2 iOS provisioning

Error típico:

- No profiles for com.gustagua.gpg.gpgMobile

Validar:

1. Bundle ID exacto en Apple.
2. API Key con permisos suficientes.
3. Integración App Store Connect activa en Codemagic.

## 8) Seguridad

1. No subir keystore ni JSON de service account al repo.
2. Mantener todo en secretos de Codemagic.
3. Rotar credenciales si se exponen.
4. Restringir accesos por rol en Google/Apple/Codemagic.

## 9) Referencia ampliada

Para versión extendida de esta guía:

- [docs/apps/gpg-mobile/release-codemagic-stores.md](apps/gpg-mobile/release-codemagic-stores.md)
