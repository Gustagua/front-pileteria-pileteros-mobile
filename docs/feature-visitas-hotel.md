# Feature: Registro de Visitas a Hoteles (Entradas/Salidas)

> **Estado**: RFC (Request for Comments)  
> **Fecha**: 2 de febrero de 2026  
> **Autor**: Desarrollo GPG  

## Resumen Ejecutivo

Sistema para registrar entradas (check-in) y salidas (check-out) de pileteros a hoteles/clientes, con notificaciones a supervisores y sincronización offline-first.

## Análisis del Sistema Legacy (GMGustagua)

### Modelo Actual

```dart
@HiveType(typeId: 17)
class Ingreso {
  DateTime createdAt;       // PK compuesta
  int idPiletero;          // PK compuesta
  DateTime? horarioIngreso;
  DateTime? horarioSalida;
  int? idHotel;
  bool sincronizado;       // Flag local
}
```

### Problemas del Legacy

| Problema | Impacto |
|----------|---------|
| Entrada y salida en mismo registro | No se puede saber si el piletero está actualmente en el hotel sin comparar timestamps |
| Sin notificaciones | Supervisor no sabe cuándo llega/sale el piletero |
| PK compuesta `(created_at, idPiletero)` | Dificulta queries y relaciones |
| Sin observaciones por evento | No se pueden agregar notas a entrada o salida individualmente |

### Qué Funciona Bien

- ✅ Modelo simple y ligero
- ✅ Sync con upsert idempotente (`onConflict: 'created_at,idpiletero'`)
- ✅ Cálculo de duración implícito
- ✅ Historial con filtros y estadísticas

---

## Diseño Propuesto

### Relación Entrada ↔ Salida: `visita_id`

La clave del diseño es el **`visita_id`** (UUID):

```
┌────────────────────────────────────────────────────────────────────────────┐
│                    RELACIÓN ENTRADA ↔ SALIDA                                │
├────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│   ENTRADA                              SALIDA                               │
│   ┌─────────────────────────┐         ┌─────────────────────────┐          │
│   │ visita_id: "abc-123"    │◄───────►│ visita_id: "abc-123"    │          │
│   │ tipo: "entrada"         │  MISMO  │ tipo: "salida"          │          │
│   │ piletero_id: "xyz"      │   ID    │ piletero_id: "xyz"      │          │
│   │ cuenta_id: "hotel-1"    │         │ cuenta_id: "hotel-1"    │          │
│   │ timestamp: 08:30        │         │ timestamp: 12:45        │          │
│   │ observacion: null       │         │ observacion: "Todo OK"  │          │
│   └─────────────────────────┘         └─────────────────────────┘          │
│                                                                             │
│   CONSTRAINT: UNIQUE(visita_id, tipo)                                       │
│   → Solo puede haber UNA entrada y UNA salida por visita_id                │
│                                                                             │
└────────────────────────────────────────────────────────────────────────────┘
```

**Flujo:**
1. **Entrada**: Se genera un nuevo `visita_id` (UUID) y se guarda localmente
2. **Salida**: Se busca el `visita_id` de la entrada activa y se reutiliza
3. **Constraint BD**: `UNIQUE(visita_id, tipo)` garantiza integridad

**¿Cómo saber si hay entrada activa?**
```dart
// En la app (local - Hive)
final entradas = visitasBox.values.where((v) => v.tipo == 'entrada');
final salidas = visitasBox.values.where((v) => v.tipo == 'salida');
final visitaIdsSalida = salidas.map((s) => s.visitaId).toSet();
final entradaActiva = entradas.firstWhereOrNull(
  (e) => !visitaIdsSalida.contains(e.visitaId)
);

// En el servidor (SQL)
SELECT e.* FROM pileteria.visitas e
WHERE e.piletero_id = :pileteroId
  AND e.tipo = 'entrada'
  AND NOT EXISTS (
    SELECT 1 FROM pileteria.visitas s
    WHERE s.visita_id = e.visita_id AND s.tipo = 'salida'
  )
ORDER BY e.timestamp DESC
LIMIT 1;
```

### Modelo de Dominio

```dart
/// Registro de visita a un cliente/hotel.
/// 
/// Entrada y salida son REGISTROS SEPARADOS vinculados por `visita_id`.
class VisitaHotel {
  /// ID único de la visita (compartido por entrada y salida).
  /// - En ENTRADA: se genera nuevo UUID
  /// - En SALIDA: se copia de la entrada activa
  final String visitaId;
  
  /// ID del trabajador.
  final String pileteroId;
  
  /// ID de la cuenta/hotel visitado.
  final String cuentaId;
  
  /// Tipo de evento.
  final TipoVisita tipo; // entrada | salida
  
  /// Timestamp del evento.
  final DateTime timestamp;
  
  /// Observaciones del piletero (opcional).
  final String? observacion;
  
  /// ID local para idempotencia en sync.
  final String clientLocalId;
  
  /// Estado de sincronización.
  final SyncStatus syncStatus;
}

enum TipoVisita { entrada, salida }
```

> **📍 GPS**: Feature futuro. El diseño de BD ya tiene columnas `latitud`, `longitud`, 
> `precision_metros` pero no se implementan en el MVP.

### ¿Por qué registros separados para entrada y salida?

| Aspecto | Registro Único (Legacy) | Registros Separados (Propuesto) |
|---------|------------------------|--------------------------------|
| **Saber si está en hotel** | Comparar `horarioIngreso != null && horarioSalida == null` | Buscar entrada sin salida con mismo `visita_id` |
| **Notificaciones** | Una sola notificación al sincronizar | Una notificación por evento (más preciso) |
| **Observaciones** | Una sola para toda la visita | Cada evento puede tener observaciones |
| **Offline** | Si no sincroniza la salida, queda colgado | Cada evento es independiente |
| **Queries** | Complejas (filtrar por NULL) | Simples con JOIN por `visita_id` |
| **Relación** | Implícita en mismo registro | Explícita via `visita_id` compartido |

**Decisión**: Registros separados vinculados por `visita_id`.

### Schema de Base de Datos

```sql
-- Schema: pileteria
CREATE TABLE pileteria.visitas (
  id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  visita_id UUID NOT NULL,                    -- Agrupa entrada+salida
  piletero_id UUID NOT NULL REFERENCES worker.profiles(id),
  cuenta_id UUID NOT NULL REFERENCES clients.cuentas(id),
  tipo TEXT NOT NULL CHECK (tipo IN ('entrada', 'salida')),
  timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  observacion TEXT,
  client_local_id TEXT,                       -- Para idempotencia
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  
  -- GPS: Preparado para futuro, no se usa en MVP
  latitud DECIMAL(10, 7),
  longitud DECIMAL(10, 7),
  precision_metros INTEGER,
  
  UNIQUE(visita_id, tipo)                     -- Solo una entrada y una salida por visita
);

CREATE INDEX idx_visitas_piletero ON pileteria.visitas(piletero_id, timestamp DESC);
CREATE INDEX idx_visitas_cuenta ON pileteria.visitas(cuenta_id, timestamp DESC);
CREATE INDEX idx_visitas_visita_id ON pileteria.visitas(visita_id);
CREATE UNIQUE INDEX idx_visitas_local_id ON pileteria.visitas(client_local_id) WHERE client_local_id IS NOT NULL;

COMMENT ON TABLE pileteria.visitas IS 'Registro de entradas y salidas de pileteros a clientes';
COMMENT ON COLUMN pileteria.visitas.visita_id IS 'UUID que agrupa entrada y salida de una misma visita';
```

**Clave del diseño**: `UNIQUE(visita_id, tipo)` garantiza que solo puede haber una entrada y una salida por cada `visita_id`.

### Notificaciones

#### Trigger de Base de Datos

```sql
-- Trigger que notifica a supervisores cuando un piletero registra entrada/salida
CREATE OR REPLACE FUNCTION pileteria.notify_visita()
RETURNS TRIGGER AS $$
DECLARE
  _piletero_nombre TEXT;
  _cuenta_nombre TEXT;
  _supervisor_ids UUID[];
  _title TEXT;
  _body TEXT;
BEGIN
  -- Obtener datos para la notificación
  SELECT nombre || COALESCE(' ' || apellido, '') INTO _piletero_nombre
  FROM worker.profiles WHERE id = NEW.piletero_id;
  
  SELECT nombre INTO _cuenta_nombre
  FROM clients.cuentas WHERE id = NEW.cuenta_id;
  
  -- Obtener supervisores asignados a esta cuenta
  SELECT ARRAY_AGG(ur.user_id) INTO _supervisor_ids
  FROM worker.user_roles ur
  JOIN worker.roles r ON r.id = ur.role_id
  JOIN worker.user_cuentas uc ON uc.user_id = ur.user_id
  WHERE r.codigo = 'supervisor_pileteria'
    AND uc.cuenta_id = NEW.cuenta_id;
  
  -- Construir mensaje según tipo
  IF NEW.tipo = 'entrada' THEN
    _title := '📥 Llegada: ' || _piletero_nombre;
    _body := 'Ha llegado a ' || _cuenta_nombre;
  ELSE
    _title := '📤 Salida: ' || _piletero_nombre;
    _body := 'Ha salido de ' || _cuenta_nombre;
  END IF;
  
  -- Encolar notificaciones para cada supervisor
  IF array_length(_supervisor_ids, 1) > 0 THEN
    INSERT INTO notifications.notifications (
      recipient_id, title, body, priority, channels,
      category, source, source_ref
    )
    SELECT 
      supervisor_id,
      _title,
      _body,
      'normal',
      ARRAY['inapp', 'push'],
      'visitas',
      'trigger:pileteria.visitas',
      'visita:' || NEW.visita_id::TEXT || ':' || NEW.tipo
    FROM UNNEST(_supervisor_ids) AS supervisor_id;
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_visita_notify
AFTER INSERT ON pileteria.visitas
FOR EACH ROW EXECUTE FUNCTION pileteria.notify_visita();
```

---

## Sistema de Colas

Esta feature utiliza el sistema de colas modular documentado en:

> 📚 **[Arquitectura de Colas Modular](./arquitectura-colas-modular.md)**

**Resumen**: Se usa un `QueueOrchestrator` con processors separados por tipo:
- `ReportProcessor` (prioridad 1) - Reportes de piscinas
- `VisitaProcessor` (prioridad 2) - Entradas/salidas de hoteles. **Retirado** (mobile#34): hoy salen por el motor nuevo, ver [`cambio-de-via-visitas.md`](./cambio-de-via-visitas.md).
- `NotificationProcessor` (prioridad 3) - Retry de notificaciones fallidas

Cada cola tiene su propio Hive box y TypeId. El orchestrator procesa en orden de prioridad.

---

## Estructura de Archivos

```
lib/
├── domain/
│   ├── entities/
│   │   └── visita_hotel.dart           # Entidad de visita
│   ├── repositories/
│   │   └── visita_repository.dart      # Interface
│   └── events/
│       └── visita_events.dart          # Eventos de dominio
│
├── data/
│   ├── datasources/
│   │   ├── visita_local_datasource.dart
│   │   └── visita_remote_datasource.dart
│   └── repositories/
│       └── visita_repository_impl.dart
│
├── infra/
│   ├── storage/
│   │   ├── adapters/
│   │   │   └── visita_queue_adapter.dart  # TypeId: 20
│   │   └── hive_config.dart            # Agregar box 'visita_queue'
│   │
│   └── sync/
│       ├── queue_orchestrator.dart     # NUEVO: Coordina todas las colas
│       ├── queue_processor.dart        # Interface base
│       ├── background_sync_service.dart # Modificar para usar orchestrator
│       └── processors/
│           ├── report_processor.dart   # Extraer lógica actual
│           ├── visita_processor.dart   # NUEVO
│           └── notification_processor.dart # NUEVO
│
├── application/
│   └── usecases/
│       ├── registrar_entrada_usecase.dart
│       └── registrar_salida_usecase.dart
│
└── presentation/
    └── features/
        └── visitas/
            ├── viewmodels/
            │   └── visita_viewmodel.dart
            └── views/
                ├── registrar_entrada_view.dart
                ├── registrar_salida_view.dart
                └── historial_visitas_view.dart
```

---

## Flujo de Datos

### Registrar Entrada

```
┌──────────────────────────────────────────────────────────────────────────┐
│                         REGISTRAR ENTRADA                                 │
├──────────────────────────────────────────────────────────────────────────┤
│                                                                           │
│  1. Usuario toca "Registrar Entrada"                                     │
│       │                                                                   │
│       ▼                                                                   │
│  2. RegistrarEntradaUseCase.execute(cuentaId)                            │
│       │                                                                   │
│       ├── Genera visitaId (UUID) nuevo                                   │
│       ├── Crea VisitaHotel(tipo: entrada, visitaId: nuevo)               │
│       └── Guarda visitaId para usarlo en la salida                       │
│            │                                                              │
│            ▼                                                              │
│  3. VisitaRepository.save(visita)                                        │
│       │                                                                   │
│       ├── Guarda en Hive (visita_queue_box) como pendiente               │
│       └── Notifica UI (stream)                                           │
│            │                                                              │
│            ▼                                                              │
│  4. QueueOrchestrator.scheduleImmediateSync('visita')                    │
│       │                                                                   │
│       └── WorkManager one-off task                                       │
│            │                                                              │
│            ▼                                                              │
│  5. [BACKGROUND] VisitaProcessor.process()                               │
│       │                                                                   │
│       ├── POST a Supabase pileteria.visitas                              │
│       │     └── Trigger: notifica supervisores                           │
│       │                                                                   │
│       ├── [Si OK] Marcar como completed, eliminar de cola                │
│       └── [Si error] Retry con backoff                                   │
│                                                                           │
└──────────────────────────────────────────────────────────────────────────┘
```

### Registrar Salida

```
┌──────────────────────────────────────────────────────────────────────────┐
│                         REGISTRAR SALIDA                                  │
├──────────────────────────────────────────────────────────────────────────┤
│                                                                           │
│  1. Usuario toca "Registrar Salida"                                      │
│       │                                                                   │
│       ▼                                                                   │
│  2. Obtener entrada activa                                               │
│       │                                                                   │
│       ├── Buscar en Hive: entrada sin salida asociada                    │
│       │   (entrada donde no existe salida con mismo visita_id)           │
│       │                                                                   │
│       ├── Si no hay → Error "No hay entrada activa"                      │
│       │                                                                   │
│       └── Recuperar el visitaId de esa entrada                           │
│            │                                                              │
│            ▼                                                              │
│  3. RegistrarSalidaUseCase.execute(visitaId)                             │
│       │                                                                   │
│       └── Crea VisitaHotel(tipo: salida, visitaId: EL MISMO de entrada)  │
│            │                                                              │
│            ▼                                                              │
│  4. Mismo flujo de sync que entrada                                      │
│                                                                           │
└──────────────────────────────────────────────────────────────────────────┘
```

---

## Hive TypeIds

Ver tabla completa en **[Arquitectura de Colas Modular](./arquitectura-colas-modular.md)**.

Relevantes para esta feature:
- TypeId **20**: `VisitaQueueItem` (box: `visita_queue`)

---

## WorkManager Tasks

Ver documentación completa en **[Arquitectura de Colas Modular](./arquitectura-colas-modular.md)**.

Relevante para esta feature:
- `com.gustagua.gpg.queueProcessorTask` - Task unificada que procesa todas las colas

---

## API de Backend

### POST /visitas

Manejado por Supabase directamente:

```dart
await supabase.from('pileteria.visitas').insert({
  'visita_id': visita.visitaId,
  'piletero_id': visita.pileteroId,
  'cuenta_id': visita.cuentaId,
  'tipo': visita.tipo.name,
  'timestamp': visita.timestamp.toIso8601String(),
  'observacion': visita.observacion,
  'client_local_id': visita.clientLocalId,
});
```

El trigger de BD se encarga de las notificaciones a supervisores.

---

## UI/UX

### Pantalla Principal

```
┌────────────────────────────────────────┐
│  Gustagua GPG              [≡]         │
├────────────────────────────────────────┤
│                                         │
│  Buenos días, Juan                     │
│                                         │
│  ┌─────────────────────────────────┐   │
│  │                                  │   │
│  │   📥 REGISTRAR ENTRADA          │   │
│  │   (actualmente en ningún hotel) │   │
│  │                                  │   │
│  └─────────────────────────────────┘   │
│                                         │
│  ─────── ó ───────                     │
│                                         │
│  ┌─────────────────────────────────┐   │
│  │                                  │   │
│  │   📋 CONTINUAR REPORTE          │   │
│  │   Hotel Paradise - Piscina 1    │   │
│  │                                  │   │
│  └─────────────────────────────────┘   │
│                                         │
│  Historial de hoy:                     │
│  • 08:30 - Hotel Paradise (entrada)   │
│                                         │
└────────────────────────────────────────┘
```

### Si hay entrada activa

```
┌────────────────────────────────────────┐
│  Gustagua GPG              [≡]         │
├────────────────────────────────────────┤
│                                         │
│  Actualmente en:                       │
│  ┌─────────────────────────────────┐   │
│  │  🏨 Hotel Paradise              │   │
│  │  Desde: 08:30 (2h 15min)        │   │
│  └─────────────────────────────────┘   │
│                                         │
│  ┌─────────────────────────────────┐   │
│  │                                  │   │
│  │   📤 REGISTRAR SALIDA           │   │
│  │                                  │   │
│  └─────────────────────────────────┘   │
│                                         │
│  ─────── ó ───────                     │
│                                         │
│  ┌─────────────────────────────────┐   │
│  │   📋 Crear Reporte              │   │
│  │   📷 Agregar Foto               │   │
│  │   📝 Agregar Observación        │   │
│  └─────────────────────────────────┘   │
│                                         │
└────────────────────────────────────────┘
```

---

## Migración (No Aplica)

Como el proyecto está en desarrollo sin usuarios en producción:
- Se crea la tabla nueva `pileteria.visitas`
- No se migran datos del legacy
- El sistema legacy puede coexistir temporalmente si se necesita

---

## Testing

### Unit Tests

```dart
group('[VISITA] RegistrarEntradaUseCase', () {
  test('crea visita con tipo entrada', () async { ... });
  test('genera visitaId único', () async { ... });
  test('guarda visitaId para reutilizar en salida', () async { ... });
});

group('[VISITA] RegistrarSalidaUseCase', () {
  test('falla si no hay entrada activa', () async { ... });
  test('usa el mismo visitaId que la entrada', () async { ... });
  test('permite agregar observación opcional', () async { ... });
});

group('[VISITA] ObtenerEntradaActivaUseCase', () {
  test('retorna entrada sin salida asociada', () async { ... });
  test('retorna null si todas las entradas tienen salida', () async { ... });
});

group('[QUEUE] VisitaProcessor', () {
  test('sube visita a Supabase', () async { ... });
  test('retry en error transitorio', () async { ... });
  test('marca completed en 409 (ya existe)', () async { ... });
});
```

---

## Checklist de Implementación

### Fase 1: Infraestructura de Colas (1-2 días)
- [ ] Crear `QueueProcessor` interface
- [ ] Crear `QueueOrchestrator`
- [ ] Refactorizar `BackgroundSyncService` para usar orchestrator
- [ ] Extraer `ReportProcessor` del código actual
- [ ] Tests de orchestrator

> 📖 Ver detalles en [Arquitectura de Colas Modular](./arquitectura-colas-modular.md)

### Fase 2: Backend (0.5 días)
- [ ] Migración: crear tabla `pileteria.visitas`
- [ ] Trigger de notificaciones
- [ ] RLS policies
- [ ] Seed de prueba

### Fase 3: Cola de Visitas (1 día)
- [ ] Crear `VisitaQueueItem` model + adapter Hive (TypeId: 20)
- [ ] Crear `VisitaProcessor`
- [ ] Agregar box `visita_queue` a HiveConfig
- [ ] Registrar processor en orchestrator
- [ ] Tests de processor

### Fase 4: Dominio y Datos (1 día)
- [ ] Entidad `VisitaHotel`
- [ ] `VisitaRepository` interface
- [ ] `VisitaLocalDataSource` (Hive)
- [ ] `VisitaRemoteDataSource` (Supabase)
- [ ] `VisitaRepositoryImpl`

### Fase 5: Use Cases (0.5 días)
- [ ] `RegistrarEntradaUseCase` - Genera `visita_id` nuevo
- [ ] `RegistrarSalidaUseCase` - Reutiliza `visita_id` de entrada activa
- [ ] `ObtenerVisitaActivaUseCase` - Busca entrada sin salida
- [ ] `ObtenerHistorialVisitasUseCase`

### Fase 6: UI (1-2 días)
- [ ] `VisitaViewModel`
- [ ] Botón entrada/salida en home
- [ ] Pantalla de historial
- [ ] Indicador de "actualmente en hotel"

---

## Riesgos y Mitigaciones

| Riesgo | Probabilidad | Impacto | Mitigación |
|--------|--------------|---------|------------|
| Piletero olvida registrar salida | Media | Bajo | Auto-cierre a las 23:59 o después de X horas |
| Conflictos en orchestrator | Baja | Alto | Tests exhaustivos, procesamiento secuencial |
| Sincronización tarda mucho | Baja | Medio | WorkManager con constraints de red |

---

## Métricas de Éxito

- [ ] 95% de visitas sincronizadas en menos de 2 minutos
- [ ] 0% de visitas perdidas (todas eventualmente sincronizan)
- [ ] Notificaciones llegan a supervisores en menos de 30s (con conexión)
- [ ] UI responde en menos de 100ms al registrar entrada/salida

---

## Referencias

- [Arquitectura de Colas Modular](./arquitectura-colas-modular.md) - Sistema de colas extensible
- [Schema Base de Datos](https://github.com/Gustagua/docs-organizacion/blob/main/docs/backend/schema.md)
- [Sistema de Notificaciones](https://github.com/Gustagua/docs-organizacion/blob/main/docs/backend/notification-system.md)
- [Convenciones de Código](https://github.com/Gustagua/docs-organizacion/blob/main/docs/convenciones.md)
