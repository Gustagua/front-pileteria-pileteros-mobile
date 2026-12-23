// lib/infra/sync/adapters/rpc_failure_classifier.dart
//
// Tabla de clasificación de respuestas del transporte del motor nuevo
// (SYNC-22, mobile#63). Es la tabla de `docs/contrato-sync.md` (docs-organizacion,
// secciones 1, 2, 3, 5 y 6), escrita como funciones puras para poder probarla
// fila por fila (T-06).
//
// Regla de oro (D-07, D-10): la clase la decide el CÓDIGO que manda el
// servidor (el `message` de la RPC, el SQLSTATE o el estado HTTP), nunca el
// texto. Un «duplicado» solo es éxito cuando el servidor dice «ya estaba» para
// la clave del trabajo; una clave duplicada de otra restricción es un dato
// repetido (inválido).

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, PostgrestException;
import 'package:sync_engine/sync_engine.dart';

import '../../auth/auth_error_classifier.dart';

/// Códigos del contrato (`message` de una RPC nueva) cuya clase es «inválido».
/// Esperar no los arregla: el servidor nunca va a aceptar el trabajo así.
const Set<String> invalidContractCodes = {
  'pileta_no_asignada',
  'producto_inexistente',
  'tarea_inexistente',
  'dato_repetido',
  'valor_fuera_de_rango',
  'hotel_no_asignado',
  'cuenta_desactivada',
};

/// Códigos del contrato cuya clase es «reintentar»: dependen de algo que
/// todavía no llegó (por ejemplo, la salida de una visita cuya entrada no está
/// en el servidor).
const Set<String> retryContractCodes = {'entrada_pendiente'};

/// Códigos de `add_product_to_report` (`success:false` con HTTP 200, sección 6
/// del contrato) cuya clase es «inválido».
const Set<String> invalidProductCodes = {
  'REPORT_NOT_FOUND',
  'NOT_OWNER',
  'EXPIRED',
  'INVALID_ITEM',
  'cuenta_desactivada',
};

/// SQLSTATE de conflictos pasajeros de la base: serialización, interbloqueo,
/// bloqueo no disponible y tiempo agotado (contrato, sección 2).
const Set<String> transientSqlStates = {'40001', '40P01', '55P03', '57014'};

/// Códigos de PostgREST que dicen «token ausente, inválido o vencido».
const Set<String> sessionPostgrestCodes = {'PGRST301', 'PGRST303'};

/// Código del error que el motor guarda cuando la llamada no tuvo respuesta a
/// tiempo (tiempo máximo agotado).
const String timeoutErrorCode = 'tiempo_agotado';

/// Código cuando no hay red (sin respuesta del servidor).
const String noNetworkErrorCode = 'sin_red';

/// El estado HTTP que salga de [error], si se puede saber.
///
/// El SDK no expone el estado de la respuesta: lo único que hay es `code`, que
/// es el del cuerpo JSON de PostgREST (`PT401`, `PGRST301`, un SQLSTATE) o, si
/// el cuerpo no era JSON (un gateway, un portal cautivo), el estado en texto.
/// Un SQLSTATE `PTnnn` hace que PostgREST responda con el estado `nnn`
/// (contrato, sección 2.1).
int? httpStatusOf(PostgrestException error) {
  final code = error.code;
  if (code == null) return null;
  final custom = RegExp(r'^PT(\d{3})$').firstMatch(code);
  if (custom != null) return int.parse(custom.group(1)!);
  if (RegExp(r'^\d{3}$').hasMatch(code)) return int.parse(code);
  return null;
}

/// Clasifica un error que lanzó la llamada a Supabase.
///
/// [hasSession] dice si el teléfono tiene sesión: PostgREST responde `42501`
/// tanto a una llamada sin usuario (HTTP 401, sin sesión) como a un permiso
/// denegado con la sesión válida (HTTP 403, inválido), y el SDK no deja ver el
/// estado. Sin sesión, `42501` es «sin sesión»; con sesión, es un despliegue
/// incompleto y se informa por [onPermissionDenied].
JobResult classifyRpcError(
  Object error, {
  required bool hasSession,
  void Function(PostgrestException error)? onPermissionDenied,
}) {
  if (error is TimeoutException) {
    return const JobRetry(
      error: JobError(
        code: timeoutErrorCode,
        message: 'El servidor tardó demasiado en responder. Se reintenta.',
      ),
      networkDown: true,
    );
  }
  if (error is PostgrestException) {
    return _classifyPostgrest(
      error,
      hasSession: hasSession,
      onPermissionDenied: onPermissionDenied,
    );
  }
  if (error is AuthException) {
    // Red caída al renovar el token: no es un rechazo de la sesión.
    if (isNetworkAuthFailure(error)) return _noNetwork;
    // El SDK no tiene sesión o la rechazó: es un estado de la cola, no un
    // error del trabajo (vuelve a pendiente sin sumar intentos).
    return const JobNeedsSession();
  }
  if (error is SocketException ||
      error is http.ClientException ||
      error is HandshakeException) {
    return _noNetwork;
  }
  // Algo que no esperábamos (un bug, una respuesta ilegible): no se pierde el
  // trabajo ni se lo da por malo. Vuelve a pendiente y queda anotado.
  return const JobRetry(
    error: JobError(
      code: 'error_inesperado',
      message: 'Algo falló al enviar. Se reintenta.',
    ),
  );
}

const _noNetwork = JobRetry(
  error: JobError(
    code: noNetworkErrorCode,
    message: 'Sin conexión. Se reintenta cuando vuelva la señal.',
  ),
  networkDown: true,
);

JobResult _classifyPostgrest(
  PostgrestException error, {
  required bool hasSession,
  void Function(PostgrestException error)? onPermissionDenied,
}) {
  final code = error.code ?? '';
  final contractCode = error.message.trim();
  final status = httpStatusOf(error);

  // 1. El código del contrato (`message` de las RPC nuevas, sección 2.1).
  if (contractCode == 'sin_sesion') return const JobNeedsSession();
  if (invalidContractCodes.contains(contractCode)) {
    return JobInvalid(error: _errorOf(contractCode, error.hint));
  }
  if (retryContractCodes.contains(contractCode)) {
    return JobRetry(error: _errorOf(contractCode, error.hint));
  }

  // 2. Sin sesión: HTTP 401 o los códigos de token de PostgREST.
  if (status == 401 || sessionPostgrestCodes.contains(code)) {
    return const JobNeedsSession();
  }

  // 3. 429: toda la cola frena. El SDK no deja leer `Retry-After`: lo decide
  //    el motor.
  if (status == 429) return const JobThrottled();

  // 4. Permiso denegado. Sin usuario es «sin sesión» (HTTP 401 de PostgREST);
  //    con la sesión válida es casi siempre un despliegue incompleto (falta un
  //    GRANT EXECUTE): inválido para ese trabajo, y se informa.
  if (code == '42501' || status == 403) {
    if (!hasSession) return const JobNeedsSession();
    onPermissionDenied?.call(error);
    return JobInvalid(
      error: _errorOf(
        'permiso_denegado',
        'El servidor no deja enviar esto. Avisá a soporte.',
      ),
    );
  }

  // 5. Clave duplicada que NO es la clave de idempotencia del trabajo: la
  //    clave del trabajo la resuelve la RPC con «ya estaba», así que un 23505
  //    que llega hasta acá es un dato repetido. Nunca es éxito (D-10).
  if (code == '23505') {
    return JobInvalid(
      error: _errorOf(
        'dato_repetido',
        'Hay un dato repetido y el servidor no lo acepta.',
      ),
    );
  }

  // 6. Pasajeros: conflicto de la base, base no disponible, 5xx.
  if (transientSqlStates.contains(code) || (status != null && status >= 500)) {
    return JobRetry(error: _errorOf(_retryCode(error), error.hint));
  }

  // 7. Código que el contrato no lista. Mientras el contrato no diga otra
  //    cosa, se reintenta: nunca se abandona un trabajo por un código que no
  //    conocemos (el trabajo queda a la vista con su código y se resalta).
  return JobRetry(error: _errorOf(_retryCode(error), error.hint));
}

String _retryCode(PostgrestException error) {
  final message = error.message.trim();
  // Un cuerpo que no es JSON (HTML de un gateway) se guarda con el estado, no
  // con el cuerpo entero.
  if (message.isEmpty || message.length > 60 || message.contains('<')) {
    return error.code ?? 'error_del_servidor';
  }
  return message;
}

JobError _errorOf(String code, String? hint) =>
    JobError(code: code, message: hint ?? '');

// ---------------------------------------------------------------------------
// Respuestas correctas
// ---------------------------------------------------------------------------

JobResult _badResponse(String what) => JobRetry(
  error: JobError(
    code: 'respuesta_invalida',
    message: 'El servidor respondió algo que no se entiende ($what).',
  ),
);

Map<String, Object?>? _asMap(Object? response) {
  if (response is Map) return response.cast<String, Object?>();
  return null;
}

/// Respuesta de `pileteria.submit_reporte_v2` (sección 3 del contrato).
///
/// Es «hecho» solo si trae el id del servidor. «Ya estaba» lo dice el
/// servidor (`ya_estaba: true` o `estado: ya_estaba`); nada se infiere.
JobResult classifySubmitReporteResponse(Object? response) {
  final map = _asMap(response);
  if (map == null || map['reporte_id'] == null) {
    return _badResponse('reporte sin id');
  }
  return JobDone(result: map, alreadyExisted: _alreadyThere(map));
}

/// Respuesta de `pileteria.registrar_ingreso` (sección 5 del contrato).
JobResult classifyRegistrarIngresoResponse(Object? response) {
  final map = _asMap(response);
  if (map == null || map['ingreso_id'] == null) {
    return _badResponse('ingreso sin id');
  }
  return JobDone(result: map, alreadyExisted: _alreadyThere(map));
}

/// Respuesta de `pileteria.add_product_to_report` (sección 6): conserva su
/// forma, con `success:false` y el código en `error`, todo con HTTP 200.
JobResult classifyAddProductResponse(Object? response) {
  final map = _asMap(response);
  final success = map?['success'];
  if (map == null || success is! bool) return _badResponse('producto');
  if (success) {
    return JobDone(result: map, alreadyExisted: map['idempotent'] == true);
  }

  final code = map['error'];
  final text = map['message'];
  if (code is! String) return _badResponse('producto sin código');
  final message = text is String ? text : null;
  if (code == 'NOT_AUTHENTICATED') return const JobNeedsSession();
  if (invalidProductCodes.contains(code)) {
    return JobInvalid(error: _errorOf(code, message));
  }
  // `INTERNAL_ERROR` y cualquier código que el contrato no liste: reintentar.
  return JobRetry(error: _errorOf(code, message));
}

bool _alreadyThere(Map<String, Object?> map) =>
    map['ya_estaba'] == true || map['estado'] == 'ya_estaba';
