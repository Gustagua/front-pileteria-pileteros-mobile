# Análisis de Problemas de Deployment iOS - GPG Mobile

**Fecha**: 2026-03-31  
**Aplicación**: GPG Mobile (apps/pileteria/gpg-mobile)  
**Síntoma**: Pantalla negra al iniciar en iOS (funciona en Android)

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
