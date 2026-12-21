# GPG Mobile - Requisitos

## 1. Contexto y Restricciones

### Entorno de Uso
- **Exteriores con luz intensa** → Tema adaptativo alto contraste
- **Salas de máquinas oscuras** → Tema oscuro
- **Conectividad inestable** (clientes alejados) → Offline-first obligatorio
- **UX simple** → Tan fácil como enviar un WhatsApp

### Restricciones Técnicas
- **Supabase plan gratuito** → Minimizar llamadas, usar delta sync
- **Android principalmente** → iOS secundario
- **Dispositivos gama media-baja** → Optimizar performance

---

## 2. Requisitos Funcionales (RF)

### Confirmados / Existentes

| ID | Requisito | Descripción | Estado |
|----|-----------|-------------|--------|
| RF1 | Crear reportes offline | Crear y subir reportes con imágenes, sync posterior | ✅ |
| RF2 | Borradores | Drafts rellenables gradualmente, persisten entre sesiones | ✅ |
| RF3 | Cache catálogos | Cuentas, piscinas, productos (stock.items), tareas | ✅ |
| RF4 | Autenticación Supabase | Auth JWT + Hive cifrado para sesión local | ✅ |
| RF5 | Listados siempre remotos | Reportes se consultan siempre desde servidor | ✅ |

### Backlog Futuro (Priorizado)

| ID | Requisito | Descripción | Prioridad |
|----|-----------|-------------|-----------|
| F1 | Tareas por piscina | Asignación de tareas + task_config para frecuencias y alertas | Alta |
| F2 | Propiedades de piscina | Salina, cerrada, climatizada, clorada, fuente | Alta |
| F3 | Vista Estado Cuentas | Último reporte por piscina, códigos de color | Alta |
| F4 | Sistema de avisos | Urgencias, stock faltante, eventos por cuenta | Media |
| F5 | Sync incremental | Invalidaciones selectivas mejoradas | Media |
| F6 | Notificaciones RT | Estado subida, llegada reportes, atrasos | Media |
| F8 | Limpieza de drafts | Auto-cleanup de drafts completados | Media |
| F9 | Tema dinámico | Basado en luz ambiente | ✅ |
| F10 | Cuenta del piletero primero | En listados, mostrar su cuenta asignada primero | Baja |
| F11 | Precarga imágenes revisión | Worker prefetch para flujo de revisión | Media |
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
| RNF2 | Sync resiliente | Reintentos idempotentes, colas persistentes cifradas | Backoff exp. 30s-15m |
| RNF3 | Minimizar Supabase | Respetar plan gratuito | Delta sync, invalidaciones |
| RNF4 | Arranque rápido | Presentar login ASAP | p95 < 3000ms |
| RNF5 | Mantenibilidad | Modularización, interfaces claras | Cobertura ≥ 40% |
| RNF6 | Observabilidad | Logs estructurados + métricas | Ver [observabilidad.md](observabilidad.md) |
| RNF7 | Seguridad local | Cifrado Hive, Supabase Auth | AES/GCM |
| RNF8 | Consistencia eventual | Catálogos toleran < 24h desactualización | Fallback 6h |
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
| Cloudflare R2 | Imágenes | Cola local hasta sync |
| Supabase Realtime | Delta sync | Fallback periódico 6h |
| Supabase RPC/Tables | Submit reportes | Reintentos con backoff |

---

## 6. Riesgos y Mitigaciones

| Riesgo | Probabilidad | Impacto | Mitigación |
|--------|--------------|---------|------------|
| Regresiones performance gama baja | Media | Alto | Feature flags, pruebas p95 |
| Tuning de retries inadecuado | Baja | Medio | Clasificador de errores, métricas |
| Adopción patrón en vistas complejas | Media | Medio | Sprints incrementales |
| Plan gratuito Supabase excedido | Baja | Alto | Monitoreo, delta sync, rate limits |
| Offline extendido (>24h) | Baja | Medio | Fallback refresh completo |
