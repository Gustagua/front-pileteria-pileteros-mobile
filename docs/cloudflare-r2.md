# Configuración Cloudflare R2 - GPG Mobile

## Visión General

GPG Mobile sube imágenes de reportes a Cloudflare R2 usando URLs firmadas.
Las credenciales de R2 **NUNCA** salen del servidor.

### Comportamiento por entorno

- **develop (local)**: usa Supabase Storage local.
- **debug / production**: usa Cloudflare R2 (Edge Function `sign-upload`).

```
┌─────────────────────────────────────────────────────────────────────────┐
│                         FLUJO DE UPLOAD                                  │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│   GPG Mobile                    Edge Function                  R2        │
│       │                              │                          │        │
│       │  1. POST /sign-upload        │                          │        │
│       │  {files: ['img.jpg']}        │                          │        │
│       │─────────────────────────────>│                          │        │
│       │                              │                          │        │
│       │                              │ (genera firma SigV4)     │        │
│       │                              │                          │        │
│       │  2. {uploadUrl, headers}     │                          │        │
│       │<─────────────────────────────│                          │        │
│       │                              │                          │        │
│       │  3. PUT uploadUrl            │                          │        │
│       │     + headers firmados       │                          │        │
│       │     + body: imagen           │                          │        │
│       │─────────────────────────────────────────────────────────>│       │
│       │                              │                          │        │
│       │  4. 200 OK                   │                          │        │
│       │<─────────────────────────────────────────────────────────│       │
│       │                              │                          │        │
│       │  5. Guardar publicUrl        │                          │        │
│       │     en reporte               │                          │        │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

## Secretos Requeridos

Configurar en Supabase (producción):

```bash
# Cloudflare Dashboard > R2 > API Tokens
supabase secrets set R2_ACCOUNT_ID="tu-account-id"
supabase secrets set R2_ACCESS_KEY_ID="tu-access-key"
supabase secrets set R2_SECRET_ACCESS_KEY="tu-secret-key"
supabase secrets set R2_BUCKET="gustagua-reportes"
supabase secrets set R2_PUBLIC_BASE="https://cdn.gustagua.com"
supabase secrets set R2_REGION="auto"
```

### Opcional: Custom S3 Host

Si hay problemas de TLS regional, se puede usar un proxy:

```bash
supabase secrets set R2_S3_HOST="s3.tu-dominio.com"
```

## Crear Bucket en Cloudflare

1. Dashboard de Cloudflare > R2 Object Storage
2. Create bucket: `gustagua-reportes`
3. Settings > Public access: Allowed
4. Crear custom domain o usar el público de R2

## Crear API Token

1. R2 > Manage R2 API Tokens
2. Create API Token
3. Permissions: Object Read & Write
4. Specify bucket: `gustagua-reportes`
5. Guardar Access Key ID y Secret Access Key

## Estructura de Objetos

Las imágenes se organizan así en R2:

```
gustagua-reportes/
├── {userId}/
│   ├── {reportId}/
│   │   ├── 1706900000000_img1.jpg
│   │   ├── 1706900000001_img2.jpg
│   │   └── ...
│   └── ...
└── ...
```

## Rate Limits

- **50 imágenes por hora** por usuario
- Implementado en la Edge Function sign-upload
- Si se excede, retorna 429 Too Many Requests

---

## Arquitectura de Repositorios (DI)

El sistema usa **Dependency Injection** para seleccionar la implementación según el entorno:

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    ImageUploadRepository (interface)                     │
├─────────────────────────────────────────────────────────────────────────┤
│  Future<Result<ImageUploadResult, ImageUploadFailure>> uploadImage()    │
│  int get maxFileSizeBytes                                                │
│  List<String> get allowedFormats                                         │
└─────────────────────────────────────────────────────────────────────────┘
                    ▲                              ▲
                    │                              │
     ┌──────────────┴──────────────┐    ┌─────────┴──────────────┐
     │  R2ImageUploadRepository    │    │ SupabaseStorage        │
     │  (prod / staging)           │    │ ImageUploadRepository  │
     │                              │    │ (local)                │
     │  - Llama sign-upload EF     │    │                        │
     │  - PUT directo a R2         │    │  - Upload directo a    │
     │  - Max 80 MB                │    │    Supabase Storage    │
     └─────────────────────────────┘    │  - Max 10 MB           │
                                         └────────────────────────┘
                    │                              │
                    └──────────────┬───────────────┘
                                   │
                          ┌────────▼────────┐
                          │  ImageUploader  │
                          │  (clasificación │
                          │   de errores)   │
                          └─────────────────┘
```

### Selección de Implementación

```dart
// En ServiceLocator y BackgroundSyncService
ImageUploadRepository _createImageUploadRepository() {
  if (EnvironmentConfig.current == GustaguaEnvironment.local) {
    return SupabaseStorageImageUploadRepository(...);
  }
  return R2ImageUploadRepository(...);
}
```

### Clasificación de Errores para la Cola

`ImageUploader` envuelve al repositorio y clasifica errores para que la cola sepa si **reintentar** o **cancelar**:

| Tipo | Acción | Códigos / Condiciones |
|------|--------|----------------------|
| **Transitorio** | 🔄 Reintenta | 5xx, 502, 503, 504, 429, 401 (token), 403 con "expired"/"signature", SocketException, TimeoutException |
| **Definitivo** | ❌ Cancela (hoy; ver nota) | 400, 404, 422, 403 (sin keywords), 413, 415, ImageTooLargeFailure, ImageFormatNotAllowedFailure |

> **Nota**: «definitivo = cancelar/omitir la foto» es la regla superada (20/12/2026). Una foto nunca se omite en silencio: queda inválida y visible y el piletero puede descartarla con constancia. Ver `docs-organizacion` (`docs/decisiones/ADR-006` punto 6, `ADR-007`, `docs/contrato-sync.md`) y [upload-system.md](upload-system.md#41-clasificación-de-errores).

---

## Archivos Relevantes

| Archivo | Descripción |
|---------|-------------|
| `supabase/functions/sign-upload/index.ts` | Edge Function que genera URLs firmadas |
| `lib/infra/edge_functions/edge_functions_service.dart` | Cliente de Edge Functions |
| `lib/data/repositories/r2_image_upload_repository.dart` | Implementación R2 (prod/staging) |
| `lib/data/repositories/supabase_storage_image_upload_repository.dart` | Implementación Storage (local) |
| `lib/infra/sync/queue_worker/image_uploader.dart` | Wrapper con clasificación de errores |
| `lib/core/service_locator.dart` | Factory que selecciona implementación |

## Testing Local

Para desarrollo local, la Edge Function requiere los secretos configurados:

```bash
# En .env.local de supabase/
R2_ACCOUNT_ID=...
R2_ACCESS_KEY_ID=...
R2_SECRET_ACCESS_KEY=...
R2_BUCKET=gustagua-reportes-dev
R2_PUBLIC_BASE=https://dev-cdn.gustagua.com
```

## Troubleshooting

### Error 403 Forbidden en PUT

- Verificar que la firma no expiró (URLs válidas por ~15 min)
- Revisar que el Content-Type del PUT coincida con el firmado
- Verificar permisos del API Token en Cloudflare

### Error 500 en sign-upload

- Revisar logs de la Edge Function
- Verificar que todos los secretos R2_* estén configurados

### Imágenes no aparecen públicamente

- Verificar que el bucket tiene public access habilitado
- Revisar la configuración del custom domain
