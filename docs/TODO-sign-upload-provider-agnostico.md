# TODO - Upload de imágenes provider-agnóstico en backend

> **Superado (diciembre de 2026).** Lo que este TODO pedía (que el cliente no conozca el proveedor) ya está: la app solo habla con `sign-upload` v3 y no conoce R2. Lo que **no** se hizo, a propósito: el respaldo en Supabase Storage. Las versiones 1 y 2 de `sign-upload` se retiraron (backend-supabase#43) y la v3 **no tiene respaldo**: si el almacenamiento no responde, contesta `almacenamiento_no_disponible` y el motor reintenta (ADR-006 y ADR-009 de `docs-organizacion`; [`cloudflare-r2.md`](cloudflare-r2.md) y [`subidor-de-fotos.md`](subidor-de-fotos.md)). El repositorio de imágenes por entorno, el `ImageUploader` y el worker de cola que menciona el texto de abajo ya no existen. Se conserva como registro del análisis de entonces.

## Objetivo

Delegar completamente la elección del storage provider al backend (Edge Function `sign-upload`) para que la app móvil no dependa de si el archivo termina en Cloudflare R2, Supabase Storage u otro proveedor futuro.

## Contexto y estado actual

### Hallazgos confirmados

1. La app elige proveedor por entorno.
   - Local: sube directo a Supabase Storage.
   - Staging/Production: sube a R2 con URL firmada.

2. La Edge Function `sign-upload` está acoplada a R2.
   - Si falta config R2, responde error y no hay fallback.

3. Existe lógica específica de errores por proveedor en el cliente.
   - Hay clasificación explícita para errores R2 y sign-upload.

4. No hay tests backend para fallback entre proveedores.

### Impacto

- Viola el principio de encapsulación: el cliente conoce el proveedor de almacenamiento.
- Aumenta costo de cambio: agregar un proveedor nuevo obliga a tocar app.
- Falla de resiliencia: si R2 no puede firmar, hoy no hay degradación segura a Supabase.

## Restricciones y decisiones de infraestructura

1. R2 actualmente usa custom host en Cloudflare: `media.gustagua.com`.
2. Se prevé agregar DNS para apuntar al base URL de Supabase cuando se habilite el fallback/control de acceso desde backend.
3. El contrato de respuesta de sign-upload debe mantenerse backward-compatible o versionarse (`v2`) para migración progresiva.

## Resultado esperado

1. La app consume un contrato único de upload firmado.
2. El backend decide provider primario/fallback.
3. El flujo intenta R2 primero y, si no puede firmar de forma segura, cae a Supabase Storage bucket.
4. La app no contiene ramas por proveedor.

## Diseño objetivo

## 1) Contrato unificado de sign-upload

Respuesta sugerida (v2):

```json
{
  "uploads": [
    {
      "fileName": "img_1.png",
      "strategy": "single",
      "provider": "r2",
      "upload": {
        "method": "PUT",
        "url": "https://media.gustagua.com/...",
        "headers": {
          "Authorization": "...",
          "x-amz-date": "...",
          "x-amz-content-sha256": "...",
          "Content-Type": "image/png"
        }
      },
      "publicUrl": "https://media.gustagua.com/...",
      "meta": {
        "objectKey": "...",
        "bucket": "..."
      }
    }
  ],
  "fallbackUsed": false,
  "providerSelected": "r2"
}
```

Si se adopta multi-intento (recomendado para resiliencia real):

```json
{
  "uploads": [
    {
      "fileName": "img_1.png",
      "attempts": [
        { "provider": "r2", "upload": { "method": "PUT", "url": "...", "headers": { "...": "..." } }, "publicUrl": "..." },
        { "provider": "supabase", "upload": { "method": "PUT", "url": "...", "headers": { "authorization": "..." } }, "publicUrl": "..." }
      ]
    }
  ],
  "providerSelected": "r2",
  "fallbackAvailable": true
}
```

## 2) Modularización de Edge Function

Estructura propuesta:

```text
supabase/functions/sign-upload/
  index.ts
  domain/
    upload_types.ts
    upload_provider.ts
  providers/
    r2_signer.ts
    supabase_storage_signer.ts
  application/
    sign_upload_usecase.ts
  infra/
    config.ts
    auth.ts
    rate_limit.ts
    logger.ts
```

## 3) Política de selección/fallback

1. Intento primario: R2.
2. Si falla por configuración inválida, credenciales o error transitorio de firma: fallback a Supabase.
3. Si falla fallback también: error consistente con código semántico (`UPLOAD_SIGNING_UNAVAILABLE`).
4. Log estructurado con `provider_selected`, `fallback_used`, `fallback_reason`.

## 4) Cambios esperados en app

1. Reemplazar selección por entorno con un repositorio único de upload firmado.
2. Mantener `EdgeFunctionsService.signUpload()` como única fuente de descriptors de upload.
3. Eliminar lógica de clasificación por proveedor en cliente y migrar a clasificación por tipo de error HTTP/network.
4. Mantener compatibilidad con respuesta actual durante transición (adapter v1/v2).

## Plan de ejecución por fases

### Fase 1 - Backend modular y fallback de firma

1. Extraer firma R2 a `providers/r2_signer.ts`.
2. Implementar `providers/supabase_storage_signer.ts`.
3. Implementar `sign_upload_usecase.ts` con política R2-first + fallback Supabase.
4. Exponer respuesta v2 sin romper v1 (feature flag o query/header de versión).

### Fase 2 - Cliente agnóstico de proveedor

1. Unificar repositorio de imágenes en app (`SignedUploadRepository` o similar).
2. Remover bifurcación por entorno en init de repositorios.
3. Adaptar worker de cola a errores genéricos de upload.

### Fase 3 - End-to-end y observabilidad

1. Métricas por provider/fallback.
2. Dashboard mínimo de tasas de fallback.
3. Test de integración cloud y test de fallback controlado.

## Criterios de aceptación

1. La app no contiene `if` por provider de storage.
2. `sign-upload` puede devolver descriptor válido aunque R2 esté degradado (fallback Supabase).
3. Se registran logs con motivo de fallback.
4. Los uploads siguen siendo accesibles por URL pública coherente con la estrategia de dominio.
5. Tests backend cubren R2 OK, R2 fail -> Supabase OK, ambos fail.

## Riesgos y mitigaciones

1. URLs públicas mixtas entre providers.
   - Mitigación: estandarizar dominio público (ej. `media.gustagua.com`) mediante proxy/CDN o mapping uniforme.

2. Diferencias de permisos/headers entre R2 y Supabase.
   - Mitigación: contrato interno común con adapter por proveedor.

3. Fallback solo en firma no cubre caída durante PUT.
   - Mitigación: contrato multi-intento o retry coordinado con segundo descriptor.

4. Basura de objetos por ausencia de delete unificado.
   - Mitigación: diseñar edge function de delete provider-agnóstica.

## Tareas concretas para delegar a un agente

1. Implementar estructura modular en `supabase/functions/sign-upload`.
2. Crear `r2_signer.ts` y `supabase_storage_signer.ts` con interfaz común.
3. Implementar use case con fallback y respuesta v2.
4. Agregar tests unitarios en función Edge (mock de providers).
5. Ajustar cliente móvil para usar contrato unificado (sin selección por entorno).
6. Mantener compatibilidad temporal con respuesta legacy.
7. Documentar variables de entorno requeridas para ambos providers.

## Variables de entorno esperadas

R2:

- `R2_ACCOUNT_ID`
- `R2_ACCESS_KEY_ID`
- `R2_SECRET_ACCESS_KEY`
- `R2_BUCKET`
- `R2_PUBLIC_BASE` (actualmente asociado a `media.gustagua.com`)
- `R2_REGION`
- `R2_S3_HOST` (opcional)

Supabase Storage fallback:

- `SUPABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY` (para signed upload desde backend)
- `SUPABASE_STORAGE_BUCKET` (ej. `reportes`)
- `SUPABASE_PUBLIC_BASE` (si se usa URL pública custom)

## Nota sobre dominio custom

Actualmente R2 usa `media.gustagua.com` como custom host. Cuando se agregue DNS apuntando al base URL de Supabase, definir explícitamente la política de URLs públicas para evitar mezcla de dominios entre providers y mantener compatibilidad con clientes existentes.
