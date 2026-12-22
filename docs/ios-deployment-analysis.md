# Análisis de Problemas de Deployment iOS - GPG Mobile

**Fecha del análisis**: 2026-03-31  
**Aplicación**: GPG Mobile (hoy `front-pileteria-pileteros-mobile`; el análisis es de cuando estaba en el monorepo, en `apps/pileteria/gpg-mobile`)  
**Síntoma**: Pantalla negra al iniciar en iOS (funciona en Android)

> **Análisis puntual, con un estado actualizado al final.** Describe el diagnóstico de marzo y los arreglos de entonces; los cinco siguen en el código. Lo que cambió después (modos de fondo, Workmanager, la subida fuera de la app) está en «Estado hoy».

## Problemas Identificados y Soluciones

### 1. ❌ CRÍTICO: Permisos Faltantes en Info.plist

**Problema**: La app usa `image_picker` pero no declara permisos de cámara/fotos.

**Solución**: Agregados en `ios/Runner/Info.plist`:
- `NSCameraUsageDescription`
- `NSPhotoLibraryUsageDescription`
- `NSPhotoLibraryAddUsageDescription`

**Impacto**: iOS rechaza silenciosamente apps sin permisos declarados → crash.

---

### 2. ❌ CRÍTICO: Entitlements File Faltante

**Problema**: Push notifications requiere archivo de entitlements.

**Solución**: Creado `ios/Runner/Runner.entitlements` con:
- `aps-environment: production`
- `keychain-access-groups`

**Impacto**: Sin entitlements, Firebase Messaging falla en inicialización.

---

### 3. ⚠️ ALTO: Error Handling Insuficiente

**Problema**: Firebase puede fallar sin manejo adecuado → crash.

**Solución**: Mejorado en `AppDelegate.swift` y `app_initialization_service.dart`:
- Try-catch con logging explícito
- Modo degradado: continuar sin Firebase si falla
- Validación de Firebase disponible antes de usar Messaging

**Impacto**: Errores de Firebase ya no crashean la app.

---

### 4. ⚠️ MEDIO: Validación de Environment Config

**Problema**: Si `dart-define` inválidos → crash sin mensaje.

**Solución**: Validación en `main.dart`:
- Verifica URL y keys antes de `runApp()`
- Pantalla de error roja si config inválida
- Logs con `print()` visibles en Xcode console

---

### 5. ⚠️ MEDIO: Logging Insuficiente

**Problema**: ConsoleLogger invisible en release builds.

**Solución**: Agregados `print()` en puntos críticos:
- `[MAIN]` - Validación environment
- `[AppDelegate]` - Inicialización Firebase/Messaging
- `[SplashScreen]` - Pasos de inicialización
- Logs estructurados con contexto (`event`, `error`, `impact`)

---

## Archivos Modificados

```
✅ ios/Runner/Info.plist                    (+7 líneas)
✅ ios/Runner/Runner.entitlements            (nuevo archivo)
✅ ios/Runner/AppDelegate.swift              (+20 líneas)
✅ lib/main.dart                             (+54 líneas)
✅ lib/infra/bootstrap/...service.dart       (+40 líneas)
✅ lib/presentation/.../splash_screen.dart   (+23 líneas)
```

---

## Testing

### Ver Logs en Dispositivo iOS

```bash
# Conectar iPhone vía USB
# Abrir Xcode → Window → Devices and Simulators
# Seleccionar dispositivo → Ver console

# Buscar logs:
[MAIN]
[AppDelegate]
[SplashScreen]
```

### Build TestFlight

```bash
# Push a rama y esperar CI
git push origin claude/analyze-ios-deploy-issues

# Codemagic construirá y subirá a TestFlight
```

---

## Estado hoy (diciembre de 2026)

- **`Info.plist`** declara solo `remote-notification` en `UIBackgroundModes`, más los tres permisos de cámara y fotos. Se quitaron `fetch` y `processing` y los identificadores `BGTaskSchedulerPermittedIdentifiers` (`com.gustagua.gpg.*`): la app ya no usa Workmanager ni tareas de fondo del sistema (SYNC-40, [`sin-cola-vieja.md`](sin-cola-vieja.md)). `AppDelegate.swift` no registra tareas ni pide `setMinimumBackgroundFetchInterval`; solo inicializa Firebase si existe `GoogleService-Info.plist` y sigue en modo degradado si no.
- **La subida con la app cerrada no existe en iOS.** La cola corre con la app abierta; al salir, iOS da solo la prórroga corta de `beginBackgroundTask` y la app avisa «quedan N fotos» ([`prorroga-ios.md`](prorroga-ios.md), ADR-005: no se hace la fase 2 de iOS salvo que las mediciones de [`observabilidad.md`](observabilidad.md) §9 lo pidan).
- **Entitlements** (`Runner.entitlements`): `aps-environment` y `keychain-access-groups`, como se creó entonces.
- **Los `print()`** de `main.dart`, `AppDelegate.swift` y `splash_screen.dart` siguen para poder leer el arranque en la consola de Xcode en un build de release; el resto de la app usa `LoggerPort`.
- **Build y publicación**: Codemagic, ver [`release-codemagic-stores.md`](release-codemagic-stores.md). El `git push` de una rama de pruebas que sugería la sección «Build TestFlight» ya no es el flujo: el release es por tag `deploy/mobile/gpg-ios@*` y lo corre Cristian.
- Swift **no se compila en Linux**: lo nativo de iOS se prueba en un iPhone (pruebas pendientes en [`cambio-de-via-reportes.md`](cambio-de-via-reportes.md)).

## Hipótesis de Causa Raíz

**Más probable**:
1. Permisos faltantes → iOS rechaza la app
2. Firebase falla → Crash en AppDelegate
3. Environment config inválido → Exception no capturada

**Solución**: Todos los fixes implementados cubren estas causas.

---

## Referencias

- [iOS Permissions](https://developer.apple.com/documentation/uikit/protecting_the_user_s_privacy)
- [App Entitlements](https://developer.apple.com/documentation/bundleresources/entitlements)
- [Firebase iOS Setup](https://firebase.google.com/docs/ios/setup)
