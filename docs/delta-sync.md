# GPG Mobile - Delta Sync (Event-Driven)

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
│  │  Trigger   │───►│ sincronizacion   │───►│ Edge Function           │  │
│  │  AFTER DML │    │ cambio (tabla)   │    │ broadcast_catalog_change│  │
│  └────────────┘    └──────────────────┘    └───────────┬─────────────┘  │
│                                                         │                │
│                                                         ▼                │
│                                            ┌─────────────────────────┐  │
│                                            │ Realtime Channel        │  │
│                                            │ hotel:{id}:catalog      │  │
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
CREATE TABLE sincronizacion_cambio (
  idcambio BIGSERIAL PRIMARY KEY,
  tipoentidad TEXT NOT NULL,        -- 'hotel', 'pileta', 'producto', etc.
  identidad TEXT NOT NULL,          -- PK de la entidad
  accion CHAR(1) NOT NULL CHECK (accion IN ('I', 'U', 'D')),
  datos JSONB,                      -- Row data (null si delete)
  idhotel BIGINT,                   -- Para segregación por hotel
  changed_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_sync_hotel_ver ON sincronizacion_cambio (idhotel, idcambio);
CREATE INDEX idx_sync_entidad ON sincronizacion_cambio (tipoentidad, identidad);
```

---

## 4. Trigger Genérico

```sql
CREATE OR REPLACE FUNCTION fn_log_catalog_change() RETURNS TRIGGER AS $$
DECLARE
  pk TEXT;
  hotel_id BIGINT;
BEGIN
  pk := to_jsonb(COALESCE(NEW, OLD))->>TG_ARGV[0];
  
  -- Obtener idhotel si existe
  IF TG_ARGV[1] IS NOT NULL THEN
    hotel_id := (to_jsonb(COALESCE(NEW, OLD))->>TG_ARGV[1])::BIGINT;
  END IF;
  
  INSERT INTO sincronizacion_cambio (tipoentidad, identidad, accion, datos, idhotel)
  VALUES (
    TG_TABLE_NAME,
    pk,
    SUBSTR(TG_OP, 1, 1),
    CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE to_jsonb(NEW) END,
    hotel_id
  );
  
  -- Notificar para Edge Function
  PERFORM pg_notify('catalog_changes_raw', json_build_object(
    't', TG_TABLE_NAME,
    'op', SUBSTR(TG_OP, 1, 1),
    'id', pk,
    'hotel', hotel_id
  )::TEXT);
  
  RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Ejemplo: aplicar a tabla hotel
CREATE TRIGGER trg_hotel_change
AFTER INSERT OR UPDATE OR DELETE ON hotel
FOR EACH ROW EXECUTE FUNCTION fn_log_catalog_change('idhotel', NULL);

-- Ejemplo: aplicar a tabla pileta (con idhotel)
CREATE TRIGGER trg_pileta_change
AFTER INSERT OR UPDATE OR DELETE ON pileta
FOR EACH ROW EXECUTE FUNCTION fn_log_catalog_change('idpileta', 'idhotel');
```

---

## 5. Payload del Evento

```json
{
  "t": "pileta",
  "op": "U",
  "id": 123,
  "ver": 10001,
  "ts": "2026-01-19T10:42:11Z",
  "data": {
    "idpileta": 123,
    "nombre": "Piscina Principal",
    "idhotel": 5,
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

## 10. Canales Realtime

| Canal | Contenido | Uso |
|-------|-----------|-----|
| `hotel:{id}:catalog` | Cambios en catálogos del hotel | Delta sync |
| `hotel:{id}:scheduler` | Cambios en configuración scheduler | Tareas programadas |
| `hotel:{id}:notificaciones` | Reportes nuevos, alertas | UI notifications |

---

## 11. Métricas

| Métrica | Descripción | Umbral |
|---------|-------------|--------|
| `delta_events_received_total` | Eventos recibidos | - |
| `catalog_delta_apply_ms` | Latencia aplicar delta | p95 < 2000ms |
| `delta_queue_lag_ms` | Lag de la cola | p95 < 5000ms |
| `fallback_runs_total` | Ejecuciones de fallback | - |
| `fallback_table_error_total{table}` | Errores por tabla en fallback | - |
| `catalog_gap_detected_total` | Gaps de versión detectados | Alerta si > 5/día |

---

## 12. Seguridad

- **RLS**: `sincronizacion_cambio` filtrado por hotel/rol
- **Edge Function**: Usa `SERVICE_ROLE_KEY` para publicar
- **HMAC opcional**: Firma de eventos para validar autenticidad
- **Rate limits**: Coalescing en Edge Function para evitar floods
