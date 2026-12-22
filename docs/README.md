# GPG Mobile - Gestor Piletería

App móvil **offline-first** para pileteros en campo.

## Overview

| Aspecto | Detalle |
|---------|---------|
| Plataforma | Android (Flutter Mobile) |
| Usuarios | Pileteros en campo |
| Modo | Offline-first con sync |
| Ubicación | `` |

## Características Clave

- ✅ Funciona sin conexión
- ✅ Sincronización automática cuando hay red
- ✅ Cola de reportes con retry automático
- ✅ Catálogos cacheados localmente con delta sync
- ✅ Temas adaptativos (sol intenso, noche)
- ✅ Cifrado local (Hive AES/GCM)
- ✅ Autenticación vía Supabase Auth (sin dispositivos/heartbeat)

---

## Documentación

| Documento | Descripción |
|-----------|-------------|
| [Arquitectura](arquitectura.md) | Capas, estructura de carpetas, principios |
| [Requisitos](requisitos.md) | RF, RNF, backlog futuro |
| [Pipeline de Reportes](pipeline-reportes.md) | Draft → cola → upload → submit |
| [Delta Sync](delta-sync.md) | Event-driven sync de catálogos (anterior) |
| [Bajada de catálogos](bajada-de-catalogos.md) | Cursor del servidor, borrados, «forzar» sin vaciar, cambio de usuario (SYNC-28) |
| [Offline Storage](offline-storage.md) | Hive boxes, cifrado, TTL |
| [Observabilidad](observabilidad.md) | Métricas, umbrales, logging |
| [Testing](testing.md) | Tags, mocking, estrategias |
| [Release Codemagic + Stores](release-codemagic-stores.md) | Build y publicación en App Store / Play Store |

---

## Requisitos Funcionales (Resumen)

| ID | Descripción | Estado |
|----|-------------|--------|
| RF1 | Crear y subir reportes con imágenes (offline → sync) | ✅ |
| RF2 | Borradores (draft) rellenables gradualmente | ✅ |
| RF3 | Cache de catálogos (cuentas, piscinas, productos, tareas) | ✅ |
| RF4 | Autenticación Supabase Auth | ✅ |
| RF5 | Listados de reportes siempre remotos (no cache) | ✅ |

## Requisitos No Funcionales (Resumen)

| ID | Descripción | Umbral |
|----|-------------|--------|
| RNF1 | Offline-first para creación y catálogos | 100% funcional |
| RNF2 | Sync resiliente e idempotente | Reintentos ilimitados |
| RNF3 | Minimizar consultas Supabase (plan gratuito) | Delta sync |
| RNF4 | Arranque rápido | p95 < 3000ms |
| RNF5 | UX extremadamente simple | < 5 taps para crear reporte |

---

## Quick Start (Desarrollo)

```bash
# Desde raíz del monorepo
cd apps/pileteria/gpg-mobile
flutter run

# O con melos
melos run build:gpg
```

## Dependencias Clave

- `gustagua_core` - Cliente Supabase, modelos base
- `gustagua_ui` - Design System
- `hive_ce` y `hive_ce_flutter` - Persistencia local (sucesor mantenido de Hive 2; ver `migracion-hive-ce.md`)
- `connectivity_plus` - Detección de red
