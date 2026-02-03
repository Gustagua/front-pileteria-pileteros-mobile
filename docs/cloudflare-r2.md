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

## Archivos Relevantes

| Archivo | Descripción |
|---------|-------------|
| `supabase/functions/sign-upload/index.ts` | Edge Function que genera URLs firmadas |
| `lib/infra/edge_functions/edge_functions_service.dart` | Cliente de Edge Functions |
| `lib/data/repositories/image_upload_repository_impl.dart` | Repositorio de imágenes |
| `lib/infra/sync/queue_worker/image_uploader.dart` | Uploader con manejo de errores |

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
