// lib/infra/sync/adapters/sign_upload_failure_classifier.dart
//
// La tabla de clasificación de `sign-upload` v3 y del `PUT` de una foto
// (docs-organizacion `docs/contrato-sync.md` §2 y §4) escrita como funciones
// puras (SYNC-23, mobile#67). Cubre D-04: una falla de una foto nunca la
// «omite»; o se reintenta, o queda inválida y visible, con su motivo.
//
// Se clasifica por **código** (`codigo` del cuerpo de error, estado HTTP),
// nunca por el texto del mensaje.

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;
import 'package:sync_engine/sync_engine.dart';

import 'sign_upload_client.dart';

/// Código de error que se guarda cuando el servidor dijo `tamano_no_coincide`.
const String sizeMismatchCode = 'tamano_no_coincide';

/// Clasifica una respuesta de error de `sign-upload`.
///
/// - [hasSession]: hay un usuario con sesión. Un 403 con la sesión válida es
///   «inválido» (casi siempre, un despliegue incompleto); sin sesión, no se
///   sabe, y se pide iniciarla.
/// - [sizeMismatchRepeated]: es la segunda vez seguida que el servidor dice
///   `tamano_no_coincide`. La primera se reintenta (se vuelve a medir el
///   archivo y se declara de nuevo); si se repite, inválido, para no subir una
///   y otra vez un archivo que cambia.
/// - [onPermissionDenied]: se llama ante un 403 con sesión, para informarlo.
JobResult classifySignUploadError(
  SignUploadException error, {
  required bool hasSession,
  bool sizeMismatchRepeated = false,
  void Function(SignUploadException error)? onPermissionDenied,
}) {
  final code = error.code;
  final status = error.status;

  // Sin respuesta (el SDK la informa con estado 0): red caída. Reintentar y
  // cortar el ciclo, igual que cualquier otra falla de conexión.
  if (status == SignUploadException.noResponseStatus) {
    return classifyNetworkError(const SocketException('sin respuesta'))!;
  }

  if (code == 'sin_sesion' || status == 401) return const JobNeedsSession();

  if (code == 'limite' || status == 429) {
    return JobThrottled(retryAfter: error.retryAfter);
  }

  switch (code) {
    case 'cuenta_desactivada':
      return _invalid(code!, 'La cuenta está desactivada.');
    case 'sin_acceso':
      // Al reemplazar: la foto es del reporte de otro usuario.
      return _invalid(
        code!,
        'No tenés permiso para subir esta foto. Avisá a soporte.',
      );
    case 'tipo_no_permitido':
      return _invalid(
        code!,
        'Este tipo de archivo no se puede subir. Sacá la foto de nuevo.',
      );
    case 'valor_fuera_de_rango':
      return _invalid(
        code!,
        'Los datos de esta foto no son válidos. Sacala de nuevo o '
        'descartala.',
      );
    case 'dato_repetido':
      return _invalid(
        code!,
        'Esta foto ya pertenece a otro reporte. Sacala de nuevo o '
        'descartala.',
      );
    case 'foto_descartada':
      return _invalid(
        code!,
        'El reporte ya quedó sin esta foto, porque antes se descartó. Si hace '
        'falta, avisá a tu supervisor.',
      );
    case sizeMismatchCode:
      if (sizeMismatchRepeated) {
        return _invalid(
          code!,
          'La foto no terminó de subirse bien dos veces seguidas. Sacala de '
          'nuevo o descartala.',
        );
      }
      return const JobRetry(
        error: JobError(
          code: sizeMismatchCode,
          message: 'La foto no llegó completa. Se vuelve a intentar.',
        ),
      );
    case 'no_encontrada':
      // Al confirmar, el servidor no la tiene: se vuelve a pedir la firma y a
      // subir desde el principio.
      return const JobRetry(
        error: JobError(
          code: 'no_encontrada',
          message: 'La foto no llegó al servidor. Se vuelve a subir.',
        ),
      );
    case 'almacenamiento_no_disponible' || 'error_interno':
      return _retry(code!, 'El servidor no está disponible. Se reintenta.');
  }

  // 403 con la sesión válida: inválido e informado (contrato §2).
  if (status == 403 && code == null) {
    if (!hasSession) return const JobNeedsSession();
    onPermissionDenied?.call(error);
    return _invalid(
      'sin_permiso',
      'No tenés permiso para subir esta foto. Avisá a soporte.',
    );
  }

  // Cualquier otra cosa que el contrato no lista (un código nuevo, un 4xx de
  // la puerta de enlace, una respuesta que no se entiende): se reintenta. Lo
  // que no sabemos clasificar no se da por perdido.
  return _retry(
    code ?? 'sign_upload_$status',
    'El servidor respondió algo inesperado. Se reintenta.',
  );
}

/// Clasifica una excepción de red o de tiempo de cualquier paso. `null` si no
/// es una falla de red conocida (el llamador decide qué hacer con las demás).
JobRetry? classifyNetworkError(Object error) {
  if (error is TimeoutException) {
    return const JobRetry(
      error: JobError(
        code: 'tiempo_agotado',
        message: 'El servidor tardó demasiado en responder. Se reintenta.',
      ),
      networkDown: true,
    );
  }
  if (error is SocketException ||
      error is HttpException ||
      error is TlsException ||
      error is ClientException) {
    return const JobRetry(
      error: JobError(
        code: 'sin_conexion',
        message: 'No hay conexión. Se reintenta cuando vuelva la señal.',
      ),
      networkDown: true,
    );
  }
  return null;
}

/// Qué hacer con el estado HTTP que devolvió el almacenamiento al `PUT`
/// (contrato §4: «El `PUT` al almacenamiento»). `null` = seguir a confirmar.
///
/// - 2xx y 412 («ya existe»): seguir a confirmar.
/// - 403 (firma vencida): reintentar pidiendo una firma nueva. Es lo esperable
///   cuando el sistema suspende la app entre el pedido de firma y el `PUT`.
/// - Cualquier otra: reintentar. El teléfono no interpreta lo que contesta el
///   almacenamiento; si algo está mal de verdad, lo dice `confirmar`.
JobResult? classifyPutStatus(int status) {
  if ((status >= 200 && status < 300) || status == 412) return null;
  if (status == 403) {
    return const JobRetry(
      error: JobError(
        code: 'firma_vencida',
        message: 'La autorización para subir venció. Se pide una nueva.',
      ),
    );
  }
  return _retry(
    'subida_http_$status',
    'El almacenamiento no aceptó la foto. Se reintenta.',
  );
}

JobInvalid _invalid(String code, String message) =>
    JobInvalid(error: JobError(code: code, message: message));

JobRetry _retry(String code, String message) =>
    JobRetry(error: JobError(code: code, message: message));
