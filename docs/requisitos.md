# GPG Mobile - Requisitos

## 1. Contexto y Restricciones

### Entorno de Uso
- **Exteriores con luz intensa** → Tema adaptativo alto contraste
- **Salas de máquinas oscuras** → Tema oscuro
- **Conectividad inestable** (clientes alejados) → Offline-first obligatorio
- **UX simple** → Tan fácil como enviar un WhatsApp

### Restricciones Técnicas
- **Supabase plan gratuito** → Minimizar llamadas: bajada de catálogos por cursor del servidor ([`bajada-de-catalogos.md`](bajada-de-catalogos.md))
- **Android principalmente** → iOS secundario
- **Dispositivos gama media-baja** → Optimizar performance

---

## 2. Requisitos Funcionales (RF)

### Confirmados / Existentes

| ID | Requisito | Descripción | Estado |
|----|-----------|-------------|--------|
| RF1 | Crear reportes offline | Crear y subir reportes con imágenes, sync posterior por la cola única del motor ([`pipeline-reportes.md`](pipeline-reportes.md)) | ✅ |
| RF2 | Borradores | Drafts rellenables gradualmente, persisten entre sesiones | ✅ |
| RF3 | Cache catálogos | Cuentas, piscinas, productos (stock.items), tareas | ✅ |
| RF4 | Autenticación Supabase | Auth JWT; hoy el SDK guarda la sesión en claro en `SharedPreferences`; desbloqueo local sin red con LUS ([`offline-storage.md`](offline-storage.md) §3) | ✅ |
| RF5 | Listados siempre remotos | Reportes se consultan siempre desde servidor | ✅ |

### Backlog Futuro (Priorizado)

| ID | Requisito | Descripción | Prioridad |
|----|-----------|-------------|-----------|
| F1 | Tareas por piscina | Asignación de tareas + task_config para frecuencias y alertas | Alta |
| F2 | Propiedades de piscina | Salina, cerrada, climatizada, clorada, fuente | Alta |
| F3 | Vista Estado Cuentas | Último reporte por piscina, códigos de color | Alta |
| F4 | Sistema de avisos | Urgencias, stock faltante, eventos por cuenta | Media |
| F5 | Sync incremental | Hecho: bajada de catálogos con el cursor del servidor ([`delta-sync.md`](delta-sync.md)) | ✅ |
| F6 | Notificaciones RT | Llegada de reportes y atrasos: notificaciones en la app ([`notifications-inapp.md`](notifications-inapp.md)). Estado de la subida: pantalla «Sincronización» y notificación de progreso ([`pantalla-sincronizacion.md`](pantalla-sincronizacion.md)) | Media |
| F8 | Limpieza de drafts | Hecho: a los 7 días, solo si el reporte llegó o se descartó ([`pipeline-reportes.md`](pipeline-reportes.md)) | ✅ |
| F9 | Tema dinámico | Basado en luz ambiente | ✅ |
| F10 | Cuenta del piletero primero | En listados, mostrar su cuenta asignada primero | Baja |
| F11 | Precarga imágenes revisión | Prefetch para el flujo de revisión (sin tarea de fondo: con la app abierta) | Media |
| F12 | Filtros revisión | Mejoras en filtros de reportes | Baja |
| F13 | Modo ahorro datos | Diferir cargas no críticas (sin comprimir fotos: ver RNF12) | Baja |
| F14 | Mejoras visuales | Hexa ID, fechas más grandes | Baja |
| F15 | Visualizador fotos | Extensiones, capturador optimizado | Baja |
| F18 | Refactor ReportForm | SRP + validaciones desacopladas | Media |

---

## 3. Requisitos No Funcionales (RNF)

| ID | Requisito | Descripción | Umbral/Métrica |
|----|-----------|-------------|----------------|
| RNF1 | Offline-first | Creación de reportes y consulta catálogos sin red | 100% funcional |
| RNF2 | Sync resiliente | Reintentos idempotentes, una sola cola persistente, nada se borra hasta que el servidor confirma, **sin máximo de intentos** | Espera creciente 15 s a 5 min ([`retry-system.md`](retry-system.md)) |
| RNF3 | Minimizar Supabase | Respetar plan gratuito | Bajada por cursor, un ciclo a la vez, sin timers periódicos |
| RNF4 | Arranque rápido | Presentar login ASAP | p95 < 3000ms (meta: hoy no se mide automáticamente) |
| RNF5 | Mantenibilidad | Modularización, interfaces claras | Capas verificadas por el análisis y por tests de estructura; sin cobertura mínima configurada |
| RNF6 | Observabilidad | Logs estructurados, reporte de errores (Sentry) y medición de la sincronización | Ver [observabilidad.md](observabilidad.md) |
| RNF7 | Seguridad local | Supabase Auth, la RLS como única barrera de permisos, ningún secreto en la app. **La sesión (access y refresh token en `SharedPreferences`) y los datos locales (borradores, catálogos, cola) no se cifran hoy**: cifrar los datos locales no está decidido ([`offline-storage.md`](offline-storage.md) §3) | Sin secretos en el cliente; solo la clave pública |
| RNF8 | Consistencia eventual | Catálogos toleran < 24h desactualización | Bajada en cada ciclo, a lo sumo cada 5 min |
| RNF9 | UX simple | Flujo lineal, pocos taps, validación amigable | < 5 taps nuevo reporte |
| RNF10 | Multi-plataforma | Sin branch code divergente | Android + iOS |
| RNF11 | Escalabilidad features | Añadir stock/notificaciones sin reescritura | Clean Architecture |
| RNF12 | Consumo datos | Modo ahorro (diferir cargas no críticas). Las fotos suben a calidad plena, sin recomprimir ni tope de tamaño en el teléfono (ADR-006 y ADR-009 de `docs-organizacion`); pasados 90 días el servidor conserva una foto por pileta y semana | Configurable (ahorro); fotos sin recomprimir |
| RNF13 | Accesibilidad visual | Alto contraste adaptable | 4 temas |
| RNF14 | Trazabilidad | Quién subió qué y cuándo, IDs determinísticos | `client_local_id` |

---

## 4. Supuestos Operativos

- **Volumen**: ≤ 20 usuarios activos diarios
- **Catálogos**: Cambios esporádicos (~1 vez/mes)
- **Imágenes**: Almacenadas como URLs en storage (no BYTEA)
- **Dispositivos**: Gama media Android, algunos iOS

---

## 5. Dependencias Externas

| Dependencia | Uso | Fallback |
|-------------|-----|----------|
| Supabase Auth | Autenticación JWT | Token refresh, sesión local |
| Supabase Postgres | Datos remotos | Hive local |
| Cloudflare R2 (detrás de Supabase: la app no lo conoce) | Imágenes, por `sign-upload` ([`cloudflare-r2.md`](cloudflare-r2.md)) | Cola local hasta sync |
| Supabase Realtime | Notificaciones en la app (no catálogos) | La notificación llega al abrir la app o por push |
| Supabase RPC | `submit_reporte_v2`, `add_product_to_report`, `registrar_ingreso`, `get_catalog_changes` | Reintentos con espera creciente, sin tope de intentos |

---

## 6. Riesgos y Mitigaciones

| Riesgo | Probabilidad | Impacto | Mitigación |
|--------|--------------|---------|------------|
| Regresiones performance gama baja | Media | Alto | Pruebas en dispositivo antes de publicar (no hay feature flags ni métricas automáticas) |
| Tuning de retries inadecuado | Baja | Medio | Clasificación por código (nunca por texto), espera creciente, medición ([`observabilidad.md`](observabilidad.md) §9) |
| Adopción patrón en vistas complejas | Media | Medio | Sprints incrementales |
| Plan gratuito Supabase excedido | Baja | Alto | Bajada por cursor, límite de firmas por hora en `sign-upload` |
| Offline extendido (>24h) | Baja | Medio | Con cursor viejo (más de 90 días) el servidor pide bajar todo; lo pendiente sale al volver la red |
