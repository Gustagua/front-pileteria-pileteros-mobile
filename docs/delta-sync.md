# GPG Mobile - Delta Sync (Event-Driven)

> **Reemplazado en parte por [`bajada-de-catalogos.md`](bajada-de-catalogos.md) (SYNC-28):** la marca ya no es la hora del teléfono sino el cursor del servidor, los borrados se aplican y la bajada corre dentro del ciclo del motor.

Sincronización de catálogos mediante eventos, sin refresh completo destructivo.

---

## 1. Objetivos

- **Evitar `clear() + refill()`** destructivo de catálogos
- **Minimizar llamadas** a Supabase (plan gratuito)
- **Propagar cambios** CRUD casi en tiempo real
- **Resiliencia offline** con fallback periódico
- **Idempotencia** en todas las operaciones de sync

---

## 2. Componentes

```
┌─────────────────────────────────────────────────────────────────────────┐
│                           BACKEND (Supabase)                             │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  ┌────────────┐    ┌──────────────────┐    ┌─────────────────────────┐  │
│  │  Trigger   │───►│ pileteria        │───►│ Edge Function           │  │
│  │  AFTER DML │    │ .sync_changes    │    │ broadcast_catalog_change│  │
│  └────────────┘    └──────────────────┘    └───────────┬─────────────┘  │
│                                                         │                │
│                                                         ▼                │
│                                            ┌─────────────────────────┐  │
│                                            │ Realtime Channel        │  │
│                                            │ cuenta:{id}:catalog     │  │
│                                            └───────────┬─────────────┘  │
│                                                         │                │
└─────────────────────────────────────────────────────────┼────────────────┘
                                                          │
                                                          ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                           CLIENTE (Flutter)                              │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  ┌───────────────────┐    ┌─────────────────────┐    ┌───────────────┐  │
│  │ CatalogEvent      │───►│ RepositorySync      │───►│ Hive Box      │  │
│  │ Subscriber        │    │ Orchestrator        │    │ (catalogs)    │  │
│  └───────────────────┘    └─────────────────────┘    └───────────────┘  │
│           │                         │                                    │
│           │                         ▼                                    │
│           │               ┌─────────────────────┐                       │
│           │               │ CatalogVersionStore │                       │
│           │               │ (lastAppliedVersion)│                       │
│           │               └─────────────────────┘                       │
│           │                                                              │
│           ▼                                                              │
│  ┌───────────────────┐                                                  │
│  │ FallbackSync      │ (cada 6h si hay gaps)                           │
│  │ Worker            │                                                  │
│  └───────────────────┘                                                  │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 3. Tabla de Cambios (Backend)

```sql
-- En schema pileteria
CREATE TABLE pileteria.sync_changes (
  id BIGSERIAL PRIMARY KEY,
  entity_type TEXT NOT NULL,        -- 'piscina', 'tarea', etc.
  entity_id TEXT NOT NULL,          -- PK de la entidad
  action CHAR(1) NOT NULL CHECK (action IN ('I', 'U', 'D')),
  data JSONB,                       -- Row data (null si delete)
  cuenta_id BIGINT,                 -- Para segregación por cuenta
  changed_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_sync_cuenta_ver ON pileteria.sync_changes (cuenta_id, id);
CREATE INDEX idx_sync_entity ON pileteria.sync_changes (entity_type, entity_id);
```

---

## 4. Trigger Genérico

```sql
CREATE OR REPLACE FUNCTION pileteria.fn_log_catalog_change() RETURNS TRIGGER AS $$
DECLARE
  pk TEXT;
  account_id BIGINT;
BEGIN
  pk := to_jsonb(COALESCE(NEW, OLD))->>TG_ARGV[0];
  
  -- Obtener cuenta_id si existe
  IF TG_ARGV[1] IS NOT NULL THEN
    account_id := (to_jsonb(COALESCE(NEW, OLD))->>TG_ARGV[1])::BIGINT;
  END IF;
  
  INSERT INTO pileteria.sync_changes (entity_type, entity_id, action, data, cuenta_id)
  VALUES (
    TG_TABLE_NAME,
    pk,
    SUBSTR(TG_OP, 1, 1),
    CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE to_jsonb(NEW) END,
    account_id
  );
  
  -- Notificar para Edge Function
  PERFORM pg_notify('catalog_changes_raw', json_build_object(
    't', TG_TABLE_NAME,
    'op', SUBSTR(TG_OP, 1, 1),
    'id', pk,
    'cuenta', account_id
  )::TEXT);
  
  RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Ejemplo: aplicar a tabla piscinas (cuenta vía join)
CREATE TRIGGER trg_piscina_change
AFTER INSERT OR UPDATE OR DELETE ON pileteria.piscinas
FOR EACH ROW EXECUTE FUNCTION pileteria.fn_log_catalog_change('id', 'cuenta_id');

-- Ejemplo: aplicar a tabla tareas (sin cuenta directa)
CREATE TRIGGER trg_tarea_change
AFTER INSERT OR UPDATE OR DELETE ON pileteria.tareas
FOR EACH ROW EXECUTE FUNCTION pileteria.fn_log_catalog_change('id', NULL);
```

---

## 5. Payload del Evento

```json
{
  "t": "piscinas",
  "op": "U",
  "id": 123,
  "ver": 10001,
  "ts": "2026-01-19T10:42:11Z",
  "data": {
    "id": 123,
    "nombre": "Piscina Principal",
    "cuenta_id": 5,
    "activo": true
  }
}
```

| Campo | Descripción |
|-------|-------------|
| `t` | Tipo de entidad (tabla) |
| `op` | Operación: I(nsert), U(pdate), D(elete) |
| `id` | Primary key de la entidad |
| `ver` | Versión secuencial (idcambio) |
| `ts` | Timestamp del cambio |
| `data` | Row data (null si delete) |

---

## 6. Cliente: CatalogEventSubscriber

```dart
class CatalogEventSubscriber {
  final _queue = PriorityQueue<CatalogEvent>(
    (a, b) => a.version.compareTo(b.version)
  );
  int _lastAppliedVersion = 0;
  
  void onEvent(CatalogEvent event) {
    // Idempotencia: ignorar eventos ya procesados
    if (event.version <= _lastAppliedVersion) {
      logger.debug('Evento ignorado (ya aplicado)', ctx: {'ver': event.version});
      return;
    }
    
    _queue.add(event);
    _drainQueue();
  }
  
  Future<void> _drainQueue() async {
    while (_queue.isNotEmpty && 
           _queue.first.version == _lastAppliedVersion + 1) {
      final event = _queue.removeFirst();
      await _orchestrator.applyEvent(event);
      _lastAppliedVersion = event.version;
      await _versionStore.save(_lastAppliedVersion);
    }
    
    // Detectar gap
    if (_queue.isNotEmpty && 
        _queue.first.version > _lastAppliedVersion + 1) {
      logger.warn('Gap detectado', ctx: {
        'expected': _lastAppliedVersion + 1,
        'got': _queue.first.version,
      });
      _scheduleFallback();
    }
  }
}
```

---

## 7. Stale-Guard (updated_at)

Regla de aplicación de deltas:

```dart
bool shouldApplyDelta(Entity incoming, Entity? existing) {
  if (existing == null) return true;
  
  // Aceptar si incoming.updated_at >= existing.updated_at
  // Esto maneja colisiones de timestamp en ms
  return incoming.updatedAt.compareTo(existing.updatedAt) >= 0;
}
```

**¿Por qué `>=` y no `>`?**
- Colisiones de timestamp (ms) en eventos consecutivos
- Regla idempotente que evita perder un UPDATE válido
- Si `updated_at` no es parseable en existente, se prefiere actualizar

---

## 8. Interfaz DeltaApplicableRepository

```dart
abstract class DeltaApplicableRepository<T> {
  /// Insert o Update una entidad
  Future<void> upsertEntity(T entity);
  
  /// Eliminar por ID
  Future<void> removeById(dynamic id);
  
  /// Aplicar batch (para fallback sync)
  Future<void> applyBatch(List<T> entities, {List<dynamic>? deletedIds});
}
```

---

## 9. Fallback Sync

Worker periódico (cada 6h) para reconciliar gaps:

```dart
class FallbackSyncWorker {
  Future<void> execute() async {
    final lastVersion = await versionStore.get();
    final lastFullSync = await settingsBox.get('lastFullSync');
    
    // Forzar refresh completo si > 6h sin sync
    if (shouldForceFullRefresh(lastFullSync)) {
      await _fullReconciliation();
      return;
    }
    
    // Sync incremental
    for (final catalog in catalogs) {
      try {
        final changes = await _fetchChanges(catalog, lastVersion);
        await _applyChanges(catalog, changes);
      } catch (e) {
        // Continuar con otras tablas si una falla
        logger.error('Fallback failed for $catalog', error: e);
        metrics.increment('fallback_table_error_total', tags: {'table': catalog});
      }
    }
    
    await settingsBox.put('lastFallbackRun', DateTime.now());
  }
  
  bool shouldForceFullRefresh(DateTime? lastFullSync) {
    if (lastFullSync == null) return true;
    return DateTime.now().difference(lastFullSync) > Duration(hours: 6);
  }
}
```

---

## 10. Catálogos con Triggers

Todos los catálogos que usa GPG Mobile tienen triggers de delta sync:

| Catálogo | Tabla | PK | Trigger |
|----------|-------|-----|---------|
| `piscinas` | `pileteria.piscinas` | `id` | ✅ |
| `propiedades` | `pileteria.propiedades` | `id` | ✅ |
| `propiedades_piscina` | `pileteria.propiedades_piscina` | `propiedad_id:piscina_id` | ✅ |
| `tareas` | `pileteria.tareas` | `id` | ✅ |
| `tareas_piscina` | `pileteria.tareas_piscina` | `tarea_id:piscina_id` | ✅ |
| `task_config` | `pileteria.task_config` | `id` | ✅ |
| `medicion_tipos` | `pileteria.medicion_tipos` | `id` | ✅ |
| `propiedad_mediciones` | `pileteria.propiedad_mediciones` | `propiedad_id:medicion_tipo_id` | ✅ |
| `items` | `stock.items` | `id` | ✅ |
| `marcas` | `stock.marcas` | `id` | ✅ |
| `categorias` | `stock.categorias` | `id` | ✅ |
| `unidades_medida` | `stock.unidades_medida` | `id` | ✅ |

**Nota sobre PKs compuestas**: Las tablas de relación (propiedades_piscina, tareas_piscina, propiedad_mediciones) usan claves primarias compuestas. El `entity_id` en `sync_changes` se genera como `"pk1:pk2"` (ej: `"3:15"` para propiedad 3, piscina 15).

---

## 11. Canales Realtime

| Canal | Contenido | Uso |
|-------|-----------|-----|
| `cuenta:{id}:catalog` | Cambios en catálogos de la cuenta | Delta sync |
| `cuenta:{id}:tasks` | Cambios en configuración de tareas | Frecuencia, alertas |
| `cuenta:{id}:notifications` | Reportes nuevos, alertas | UI notifications |

---

## 12. Métricas

| Métrica | Descripción | Umbral |
|---------|-------------|--------|
| `delta_events_received_total` | Eventos recibidos | - |
| `catalog_delta_apply_ms` | Latencia aplicar delta | p95 < 2000ms |
| `delta_queue_lag_ms` | Lag de la cola | p95 < 5000ms |
| `fallback_runs_total` | Ejecuciones de fallback | - |
| `fallback_table_error_total{table}` | Errores por tabla en fallback | - |
| `catalog_gap_detected_total` | Gaps de versión detectados | Alerta si > 5/día |

---

## 13. Seguridad

- **RLS**: `pileteria.sync_changes` filtrado por cuenta/rol
- **Edge Function**: Usa `SERVICE_ROLE_KEY` para publicar
- **Auth**: Vía Supabase Auth (JWT), sin firma adicional en eventos
- **Rate limits**: Coalescing en Edge Function para evitar floods
