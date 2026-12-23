// lib/infra/sync/adapters/photo_replacement.dart
//
// «Sacar de nuevo» le avisa al servidor que la foto se reemplazó (mobile#147;
// decisión de Cristian del 22/12/2026, «El servidor reemplaza»; contrato de
// sincronización §4, «Reemplazar una foto»). Lo usan el subidor, antes de subir
// la foto nueva, y «Descartar», antes de descartarla.

import 'photo_job_payload.dart';
import 'sign_upload_client.dart';

/// Estado con el que queda hecho el trabajo de una foto nueva que no se subió
/// porque la original ya había llegado.
const String originalArrivedState = 'original_ya_llegada';

/// Con [originalArrivedState], la clave del resultado que dice el `foto_id` de
/// la original que está en el servidor: la limpieza la trata como confirmada.
const String originalPhotoIdKey = 'original';

/// Código con el que se reintenta un reemplazo que el servidor no termina de
/// aceptar ni de rechazar.
const String unresolvedReplacementCode = 'reemplazo_sin_resolver';

/// Pide al servidor que la foto de [payload] tome el lugar de las que
/// reemplaza, en orden (vieja → siguiente). Cada paso es idempotente: un corte
/// en el medio se resuelve repitiendo todo.
///
/// Devuelve `null` cuando el servidor ya espera la foto nueva y no las viejas,
/// o la foto vieja que **ya había llegado** (la nueva no se envía).
///
/// Si el servidor responde `vinculada`, contesta según su registro, sin mirar
/// el archivo. Por eso se le pide `subir` de la foto vieja con el tamaño
/// ([bytes]) y el tipo de la nueva (decisión del orquestador del 23/12/2026):
/// - `ya_subida`: la original está: es la que se devuelve;
/// - si pide subirla (`faltante`), el archivo se perdió en el servidor y la
///   vieja volvió a quedar pendiente: se repite «reemplazar».
///
/// Las fallas salen como las del cliente ([SignUploadException], de red o de
/// tiempo): quien llama las clasifica.
Future<ReplacedPhoto?> replaceOnServer({
  required SignUploadApi api,
  required PhotoJobPayload payload,
  required int bytes,
  required Duration timeout,
}) async {
  final ids = [
    for (final replaced in payload.replaces) replaced.photoId,
    payload.photoId,
  ];
  for (var i = 0; i + 1 < ids.length; i++) {
    Future<ReplaceState> replace() => api
        .replace(
          photoId: ids[i],
          newPhotoId: ids[i + 1],
          reportLocalId: payload.reportLocalId,
        )
        .timeout(timeout);

    if (await replace() == ReplaceState.replaced) continue;
    final reply = await api
        .requestUpload(
          photoId: ids[i],
          reportLocalId: payload.reportLocalId,
          bytes: bytes,
          mimeType: payload.mimeType,
        )
        .timeout(timeout);
    if (reply is SignUploadAlreadyUploaded) return payload.replaces[i];
    if (await replace() != ReplaceState.replaced) {
      throw const SignUploadException(
        status: 200,
        code: unresolvedReplacementCode,
      );
    }
  }
  return null;
}

/// Lo que se hace cuando la original ya había llegado: [payload] es la foto
/// nueva, que no se envía, y [original] la que está en el servidor.
typedef OriginalArrivedHandler =
    Future<void> Function(
      String ownerId,
      PhotoJobPayload payload,
      ReplacedPhoto original,
    );
