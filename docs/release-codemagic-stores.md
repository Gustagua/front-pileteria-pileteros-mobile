# GPG Mobile: Codemagic + App Store + Play Store

Guía operativa para compilar y publicar GPG Mobile desde Codemagic hacia:

- Apple TestFlight / App Store Connect
- Google Play Console (track Internal)

Estado actual en el repositorio:

- Ya existe configuración de firma Android por keystore en [android/app/build.gradle.kts](../android/app/build.gradle.kts).
- Bundle ID iOS actual: com.gustagua.gpg.gpgMobile en [ios/Runner.xcodeproj/project.pbxproj](../ios/Runner.xcodeproj/project.pbxproj#L371).
- Application ID Android actual: com.gustagua.gpg en [android/app/build.gradle.kts](../android/app/build.gradle.kts#L33).
- Pipeline CI agregado: [codemagic.yaml](../../../codemagic.yaml).

## 1) Prerrequisitos

## 1.1 Apple Developer

1. Tener cuenta activa de Apple Developer.
2. Tener app creada en App Store Connect con el mismo Bundle ID:
   - com.gustagua.gpg.gpgMobile
3. En App Store Connect, crear una API Key con permisos de:
   - App Manager
   - Certificates, Identifiers & Profiles
4. Guardar:
   - Issuer ID
   - Key ID
   - archivo .p8

## 1.2 Google Play Developer

1. Tener app creada en Play Console con package name:
   - com.gustagua.gpg
2. Crear Service Account en Google Cloud y vincularla en Play Console.
3. Descargar JSON de la Service Account.
4. Asegurar permisos mínimos:
   - Release to production, exclude devices, and use Play App Signing
   - View app information

## 1.3 Firma Android

1. Mantener un upload keystore estable (no regenerarlo por release).
2. Confirmar alias y contraseñas del keystore.
3. Convertir el .jks a base64 para subirlo como variable secreta en Codemagic.
4. Un build de release (`assembleRelease`, `bundleRelease`) **falla** si no existe `android/key.properties` (o le falta `keyAlias`, `keyPassword`, `storeFile` o `storePassword`): ya no se firma con la clave de debug. Codemagic genera ese archivo antes de compilar (ver `codemagic.yaml`). Para correr en local sin keystore usá builds debug o profile.

Ejemplo (macOS/Linux):

```bash
base64 -i upload-keystore.jks | pbcopy
```

Ejemplo (PowerShell):

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks"))
```

## 2) Crear app en Codemagic

1. Entrar a Codemagic y conectar el repositorio.
2. Elegir configuración por YAML.
3. Verificar que detecte [codemagic.yaml](../../../codemagic.yaml).
4. Configurar dos workflows:
   - gpg_mobile_android_release
   - gpg_mobile_ios_release

## 3) Configurar variables y secretos en Codemagic

Crear 4 grupos de variables en Codemagic.

## 3.1 Grupo gpg_mobile_shared

Variables (Secret text):

- SUPABASE_URL_STAGING
- SUPABASE_ANON_KEY_STAGING
- SUPABASE_PUBLISHABLE_KEY_STAGING
- SUPABASE_URL_PROD
- SUPABASE_ANON_KEY_PROD
- SUPABASE_PUBLISHABLE_KEY_PROD
- SENTRY_DSN (opcional: DSN del proyecto de Sentry del mobile; si falta, la app compila y corre sin reportar errores)
- SENTRY_AUTH_TOKEN, SENTRY_ORG y SENTRY_PROJECT (opcionales: token propio de permiso mínimo, solo para subir símbolos de depuración; si falta alguno, el workflow salta la subida)

Notas:

- Si no usan publishable key distinta, pueden repetir el mismo valor de anon key.
- Estas variables se inyectan como --dart-define en el build.

## 3.2 Grupo gpg_mobile_android

Variables (Secret text):

- CM_KEYSTORE_BASE64
- CM_KEYSTORE_PASSWORD
- CM_KEY_ALIAS
- CM_KEY_PASSWORD
- GCLOUD_SERVICE_ACCOUNT_CREDENTIALS

Notas:

- GCLOUD_SERVICE_ACCOUNT_CREDENTIALS debe contener el JSON completo de la Service Account.
- El workflow decodifica CM_KEYSTORE_BASE64 y genera android/key.properties en CI.

## 3.3 Grupo gpg_mobile_ios

Configurar integración de App Store Connect en Codemagic:

1. Teams > Integrations > App Store Connect.
2. Cargar Issuer ID, Key ID, y archivo .p8.
3. Guardar la integración con nombre: codemagic.

Nota:

- Si usas otro nombre de integración, actualizar [codemagic.yaml](../../../codemagic.yaml) en la sección integrations.app_store_connect.

## 3.4 Variables opcionales de versionado

El build usa:

- Build name desde [pubspec.yaml](../pubspec.yaml#L3)
- Build number desde PROJECT_BUILD_NUMBER (autoincremental de Codemagic)

## 4) Primera corrida recomendada

## 4.1 Android

1. Ejecutar workflow gpg_mobile_android_release.
2. Verificar artefactos:
   - .aab
   - mapping.txt
3. Confirmar publicación automática en Play Internal.

## 4.2 iOS

1. Ejecutar workflow gpg_mobile_ios_release.
2. Verificar que el paso de signing cree/obtenga certificados y profiles.
3. Verificar artefacto .ipa.
4. Confirmar subida a TestFlight.

## 5) Release checklist por versión

Antes de lanzar una versión:

1. Actualizar versión en [pubspec.yaml](../pubspec.yaml#L3) con formato x.y.z+n.
2. Confirmar notas de release internas.
3. Ejecutar tests mínimos locales:
   - flutter test
4. Merge a main.
5. Lanzar workflows de Codemagic.
6. Validar en TestFlight y track Internal.
7. Promocionar a producción desde cada consola.

## 6) Flujo sugerido de promoción

1. Publicar Android en Internal.
2. Publicar iOS en TestFlight (grupo interno).
3. Validar smoke tests:
   - login
   - sincronización inicial
   - crear borrador
   - subir reporte con foto
   - recepción de push
4. Promover Android a producción.
5. Enviar iOS a review de App Store.

## 7) Troubleshooting rápido

## 7.1 Error de firma Android

Síntoma:

- Keystore was tampered with, or password incorrect

Revisar:

1. CM_KEYSTORE_BASE64 corresponde al archivo correcto.
2. CM_KEYSTORE_PASSWORD y CM_KEY_PASSWORD.
3. CM_KEY_ALIAS existe en el keystore.

## 7.2 Error iOS de provisioning/profile

Síntoma:

- No profiles for com.gustagua.gpg.gpgMobile

Revisar:

1. Bundle ID exacto en Apple.
2. Permisos de API Key en App Store Connect.
3. Integración app_store_connect activa en Codemagic.

## 7.3 Error de runtime por entorno

Síntoma:

- fallo al inicializar Supabase o configuración vacía

Revisar:

1. Variables SUPABASE_* cargadas en gpg_mobile_shared.
2. GUSTAGUA_ENV en workflow (production/staging).
3. Logs del paso flutter build para validar dart-define.

## 8) Recomendaciones de seguridad

1. No versionar keystore, key.properties ni JSON de service account.
2. Rotar credenciales si alguna estuvo expuesta en historial.
3. Mantener acceso mínimo en Apple/Google/Codemagic.
4. Usar un solo upload keystore por app para evitar bloqueos en Play.
