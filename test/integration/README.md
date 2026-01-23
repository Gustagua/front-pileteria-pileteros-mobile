# Tests de Integración - GPG Mobile

Esta carpeta contiene tests de integración que verifican el flujo completo de sincronización de reportes con Supabase.

## Requisitos

1. **Supabase CLI local corriendo**:
   ```bash
   cd gustagua
   supabase start
   ```

2. **Base de datos reseteada con seeds**:
   ```powershell
   .\scripts\reset-supabase.ps1
   ```

3. **Usuario de debug creado**: `debug@debug.com` / `debug`

## Archivos de Test

### `offline_upload_test.dart`
Tests de flujo offline usando solo Hive (sin Supabase).
- Crear drafts sin conexión
- Encolar para subida posterior
- Idempotencia con `client_local_id`
- Manejo de reintentos

**Tags**: `[OFFLINE]`

### `supabase_upload_test.dart`
Tests de integración real con Supabase local.
- Subida exitosa de reportes con mediciones y tareas
- Verificación de datos en Supabase
- Idempotencia con constraint UNIQUE
- Cola de subida con verificación end-to-end
- Reconexión después de pérdida de conexión

**Tags**: `[UPLOAD]`, `[ROLLBACK]`, `[QUEUE]`, `[RECONNECT]`, `[FALLBACK]`

### `worker_atomicity_test.dart`
Tests de atomicidad y recuperación de fallos.
- Fallo a mitad de transacción multi-tabla
- Recuperación de datos parciales
- Verificación de integridad con DELETE CASCADE
- Idempotencia bajo condiciones adversas

**Tags**: `[ATOMICITY]`

## Ejecutar Tests

### Todos los tests de integración
```bash
cd apps/pileteria/gpg-mobile
flutter test test/integration/
```

### Tests específicos por archivo
```bash
flutter test test/integration/offline_upload_test.dart
flutter test test/integration/supabase_upload_test.dart
flutter test test/integration/worker_atomicity_test.dart
```

### Tests filtrados por tag
```bash
# Solo tests de subida
flutter test test/integration/ --plain-name '[UPLOAD]'

# Solo tests de atomicidad
flutter test test/integration/ --plain-name '[ATOMICITY]'

# Solo tests de rollback
flutter test test/integration/ --plain-name '[ROLLBACK]'
```

## Escenarios Probados

### Happy Path
- ✅ Reporte con mediciones se sube correctamente
- ✅ Reporte con tareas se sube correctamente
- ✅ Múltiples reportes se suben en secuencia

### Idempotencia
- ✅ `client_local_id` previene duplicados
- ✅ Constraint UNIQUE rechaza inserts duplicados
- ✅ Segundo intento detecta existente y no duplica

### Fallos Parciales
- ✅ Fallo después de insertar reporte (sin mediciones)
- ✅ Fallo después de mediciones (sin tareas)
- ✅ Recuperación: completar datos faltantes en siguiente intento

### Cola de Subida
- ✅ Items encolados se procesan en orden FIFO
- ✅ Error en un item no bloquea los siguientes
- ✅ Max reintentos marca item como failed

### Integridad
- ✅ DELETE CASCADE limpia mediciones y tareas
- ✅ No quedan datos huérfanos después de cleanup

## Bugs Conocidos Documentados

### Fallo Parcial No Recuperable (worker actual)
Si el worker inserta el reporte pero falla al insertar mediciones:
1. El reporte queda en DB sin mediciones
2. El siguiente intento detecta que el reporte existe (idempotencia)
3. El worker NO inserta las mediciones faltantes

**Solución propuesta**: Modificar el worker para verificar si el reporte existente tiene todos los datos esperados antes de marcarlo como completado.

## Estructura de Datos de Test

Los tests usan los siguientes IDs del seed `test_mediciones.sql`:

| Entidad | ID | Descripción |
|---------|---|----|
| Piscina | 1 | Piscina Principal (Hotel Sol) |
| MedicionTipo pH | 1 | pH |
| MedicionTipo Cloro | 2 | Cloro libre |
| Tarea | 1 | Barrefondo |

## Tips para Debugging

### Ver logs del test
```bash
flutter test test/integration/supabase_upload_test.dart --reporter=expanded
```

### Verificar datos en Supabase Studio
1. Abrir http://localhost:54323
2. Ir a Table Editor > pileteria.reportes
3. Filtrar por `client_local_id` LIKE 'test_%'

### Limpiar datos de test manualmente
```sql
DELETE FROM pileteria.reportes WHERE client_local_id LIKE 'test_%';
```
