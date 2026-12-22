# Fotos y Cloudflare R2 - GPG Mobile

Las fotos de los reportes terminan en Cloudflare R2, pero **la app no conoce R2**: solo habla con Supabase (ADR-009 de `docs-organizacion`, «R2 detrás de Supabase»; ADR-002, solo la clave pública en el cliente). Las credenciales, el bucket, el dominio público y el límite por hora son del servidor. Este documento cuenta lo que hace el teléfono; lo del servidor está en `backend-supabase:docs/sign-upload-v3.md` y el contrato en `docs/contrato-sync.md` §4 de `docs-organizacion`.

## Qué hace el teléfono

El subidor de fotos del motor de sincronización ([`subidor-de-fotos.md`](subidor-de-fotos.md), `PhotoUploadTransport`) sube cada foto en tres pasos contra la Edge Function `sign-upload` **versión 3** (la única que existe: las versiones 1 y 2 se retiraron en backend-supabase#43):

```
 Teléfono                         Supabase (sign-upload v3)                  R2
    │  1. accion: "subir"                  │                                  │
    │     {foto_id, reporte_local_id,      │                                  │
    │      bytes, tipo}                    │                                  │
    │─────────────────────────────────────>│                                  │
    │  {estado: "subir", url,              │                                  │
    │   encabezados, vence_en}             │                                  │
    │<─────────────────────────────────────│   (o estado: "ya_subida")        │
    │  2. PUT url + encabezados tal cual   │                                  │
    │     (el archivo, en streaming)       │                                  │
    │─────────────────────────────────────────────────────────────────────────>│
    │  3. accion: "confirmar", {foto_id}   │  HEAD: ¿existe y pesa lo declarado?
    │─────────────────────────────────────>│─────────────────────────────────>│
    │  {estado: "subida" | "vinculada"}    │                                  │
    │<─────────────────────────────────────│                                  │
```

- La foto queda **hecha al confirmar**, no al terminar el `PUT`. El servidor arma la clave del objeto (`reportes/<usuario>/<reporte_local_id>/<foto_id>.<ext>`; el usuario sale del token): pedir la firma de nuevo da la misma clave, así que reintentar no duplica nada.
- La dirección es **firmada con encabezados** (`Content-Type`, `Content-Length` y `If-None-Match: *`), que se mandan tal cual en el `PUT`. Vence a los 15 minutos; un 403 en el `PUT` es «firma vencida» y se pide una nueva.
- **Sin tope de tamaño y sin recomprimir**: las fotos suben a calidad plena (decisión de Cristian, 18/12/2026; ADR-006). El tamaño declarado sí se verifica al confirmar.
- El teléfono no guarda ninguna URL pública: `submit_reporte_v2` recibe solo los ids de las fotos y el servidor arma las URL al vincularlas.
- Si no hay R2 configurado o no responde, el servidor contesta `almacenamiento_no_disponible` (503): el trabajo se reintenta. **No hay respaldo en Supabase Storage**, tampoco en desarrollo local: para probar una subida real contra el Supabase local hace falta configurar los secretos `R2_*` en la función (ver el documento del backend).
- Límite por usuario: 100 firmas nuevas por hora (configurable en el servidor). Al excederlo, 429 con `Retry-After`: el motor frena toda la subida hasta entonces ([`retry-system.md`](retry-system.md)).

## Cómo se clasifican las fallas

Por código, nunca por texto. La tabla completa está en [`subidor-de-fotos.md`](subidor-de-fotos.md) (`sign_upload_failure_classifier.dart`): `sin_sesion` frena sin contar intento; `limite` frena con `Retry-After`; `tipo_no_permitido`, `valor_fuera_de_rango`, `dato_repetido` y `foto_descartada` dejan la foto **inválida y visible** (nunca se omite en silencio; el piletero puede volver a sacarla o descartarla con constancia); lo demás (`tamano_no_coincide` una vez, `no_encontrada`, 5xx, `almacenamiento_no_disponible`, sin red) se reintenta con espera creciente y sin límite de intentos.

## Archivos relevantes

| Archivo | Descripción |
|---|---|
| `lib/infra/sync/adapters/photo_upload_transport.dart` | El transporte de los trabajos `photo`: firmar, `PUT`, confirmar |
| `lib/infra/sync/adapters/sign_upload_client.dart` | Cliente de `sign-upload` (`subir`, `confirmar`, `descartar`) |
| `lib/infra/sync/adapters/object_put_client.dart` | `PUT` en streaming con corte si no avanza ningún byte en 30 s |
| `lib/infra/sync/adapters/sign_upload_failure_classifier.dart` | Códigos de `sign-upload` y del `PUT` → resultado del trabajo |
| `lib/infra/sync/adapters/photo_job_payload.dart` | Lo que lleva el trabajo (`fotoId`, `reporteLocalId`, ruta relativa, bytes, tipo) |
| `lib/infra/sync/photo_cleanup/photo_file_sweeper.dart` | Cuándo se borra el archivo del teléfono ([`limpieza-de-fotos.md`](limpieza-de-fotos.md)) |

## Ver las fotos (lectura firmada)

Las fotos son privadas (ADR-009): el detalle de un reporte nunca usa la URL guardada. `ReportPhotoLoader` (`lib/data/services/report_photo_loader.dart`) busca, en orden:

1. el archivo que sigue en el teléfono (por `foto_id`, en los trabajos de envío);
2. la copia en caché, con el **id de la foto** como clave (así una foto ya vista se ve sin conexión);
3. el link firmado que da la Edge Function `sign-read` (`backend-supabase:docs/sign-read.md`), que se renueva al vencer.

Si no se puede, el aviso depende del motivo: sesión vencida (401), foto no disponible para el usuario (403) o falla de red o del servidor (la única con «Reintentar»). Una descarga sin avance por 30 s se corta en `StallTimeoutFileService`, así el reintento vuelve a pedir. Las archivadas no piden nada; una foto pendiente que no está en el teléfono y las descartadas se avisan debajo de la galería, igual que las que se ven desde el teléfono porque todavía no se enviaron (`pantalla-sincronizacion.md`).

## Las fotos viejas

El servidor puede archivar o reducir las fotos de más de 90 días (ADR-009; retención y borrado son decisión de Cristian). La app lo ve como una foto «archivada» en el detalle de un reporte, sin red ni zoom (`ReportImageGallery`, #74). No cambia nada de la subida.

## Troubleshooting (lado teléfono)

- **Una foto queda «inválida»**: mirar el motivo en la pantalla «Sincronización» ([`pantalla-sincronizacion.md`](pantalla-sincronizacion.md)); `archivo_no_encontrado` o `archivo_vacio` significa que el archivo local ya no está.
- **Todas las fotos esperan**: puede ser «Subir fotos solo con Wi-Fi» ([`fotos-solo-wifi.md`](fotos-solo-wifi.md)) o un 429 en curso (la pantalla dice cuánto falta).
- **`almacenamiento_no_disponible` en desarrollo**: faltan los secretos `R2_*` en la Edge Function; es del backend (`backend-supabase:docs/sign-upload-v3.md`).
- Los secretos de R2, la creación del bucket y los tokens **nunca** van en este repo ni en la app (el repo es público).
