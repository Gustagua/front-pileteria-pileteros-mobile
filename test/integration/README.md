# Tests de integración - GPGustagua

Tests que necesitan un Supabase real o local. **No corren en `bin/check.sh` ni en el CI de PR** (`analysis_options.yaml` también los excluye del análisis).

## Requisitos

1. Supabase CLI local corriendo (`supabase start`).
2. Base de datos reseteada con seeds.
3. Usuario de debug creado: `debug@debug.com` / `debug`.

## Archivos

### `report_form_e2e_test.dart`
Flujo completo de un reporte: crear, cargar mediciones, tareas y productos, guardar el borrador, volver a abrirlo, editar y verificar contra Supabase.

## Qué se retiró

Los tests de la cola vieja (`modular_queue_test`, `offline_upload_test`, `supabase_upload_test`, `worker_atomicity_test`) y el de subida a R2 con el repositorio viejo (`r2_cloud_upload_test`) se borraron junto con esa cola (SYNC-40, mobile#44). La cola de sincronización es una sola: el motor de `packages/sync_engine`, con sus tests en `test/infra/sync/` y `packages/sync_engine/test/`.

## Ejecutar

```bash
flutter test test/integration/report_form_e2e_test.dart
```
