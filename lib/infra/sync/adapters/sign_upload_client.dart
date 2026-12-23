// lib/infra/sync/adapters/sign_upload_client.dart
//
// Cliente de `sign-upload` versión 3 (SYNC-12 en backend, SYNC-23 acá). El
// teléfono pide a Supabase dónde subir cada foto y avisa cuándo terminó; no
// conoce R2. Contrato: `docs/contrato-sync.md` §4 de docs-organizacion y
// `docs/sign-upload-v3.md` de backend-supabase.

import 'package:supabase_flutter/supabase_flutter.dart'
    show FunctionException, FunctionsFetchException, SupabaseClient;

/// Qué contestó `sign-upload` a un pedido «subir».
sealed class SignUploadReply {
  const SignUploadReply();
}

/// El servidor pide subir el archivo: `PUT` a [url] con [headers] tal cual.
///
/// [missing] es `true` cuando el registro daba la foto por subida pero su
/// objeto ya no está en el almacenamiento (`motivo: "faltante"`): se sube de
/// nuevo igual que cualquier otra.
final class SignUploadUpload extends SignUploadReply {
  const SignUploadUpload({
    required this.url,
    required this.headers,
    this.expiresAt,
    this.missing = false,
  });

  final Uri url;
  final Map<String, String> headers;
  final DateTime? expiresAt;
  final bool missing;
}

/// El servidor ya tiene la foto: no hay nada que subir.
final class SignUploadAlreadyUploaded extends SignUploadReply {
  const SignUploadAlreadyUploaded();
}

/// Qué quedó de la foto en el servidor tras confirmar.
enum ConfirmedState {
  /// El objeto existe y pesa lo declarado.
  uploaded('subida'),

  /// Además quedó unida a su reporte. Es la que habilita limpiar el archivo
  /// local (lo hace otro trabajo, no el de subida).
  linked('vinculada');

  const ConfirmedState(this.wireName);

  final String wireName;
}

/// Qué contestó el servidor a un pedido «reemplazar».
enum ReplaceState {
  /// La nueva ocupa el lugar de la vieja: la vieja ya no se espera.
  replaced('reemplazada'),

  /// La vieja ya había llegado a su reporte: no se tocó nada, tampoco se
  /// declaró la nueva.
  linked('vinculada');

  const ReplaceState(this.wireName);

  final String wireName;
}

/// `sign-upload` respondió con un error (o con algo que no se entiende).
///
/// Se clasifica por [code] y, si el cuerpo no lo trae, por [status]; nunca por
/// el texto del mensaje.
final class SignUploadException implements Exception {
  const SignUploadException({
    required this.status,
    this.code,
    this.message,
    this.retryAfter,
  });

  /// Estado que se usa cuando la llamada no obtuvo ninguna respuesta (el SDK
  /// lo informa como `0`).
  static const int noResponseStatus = 0;

  /// Estado HTTP de la respuesta, o [noResponseStatus] si no hubo.
  final int status;

  /// `codigo` del cuerpo de error (`sin_sesion`, `limite`, …), si vino.
  final String? code;

  /// `mensaje` del servidor. Solo para el registro: no se muestra ni se lee.
  final String? message;

  /// `retry_after` del cuerpo (segundos), si vino.
  final Duration? retryAfter;

  @override
  String toString() => 'SignUploadException($status ${code ?? '-'})';
}

/// Los pedidos de `sign-upload` que usa la app.
///
/// Las dos implementaciones son idempotentes del lado del servidor: pedir
/// dos veces lo mismo da la misma clave y el mismo resultado. Las fallas llegan
/// como [SignUploadException] (el servidor contestó) o como la excepción de red
/// que corresponda (no contestó).
abstract interface class SignUploadApi {
  /// `accion: "subir"`. [bytes] es el tamaño exacto del archivo.
  Future<SignUploadReply> requestUpload({
    required String photoId,
    required String reportLocalId,
    required int bytes,
    required String mimeType,
  });

  /// `accion: "confirmar"`. El servidor consulta el objeto: solo responde bien
  /// si existe y pesa lo declarado.
  Future<ConfirmedState> confirm({required String photoId});

  /// `accion: "descartar"`. El servidor deja constancia (aunque la foto nunca se
  /// haya firmado) y el reporte pasa a mostrar «1 foto no se pudo enviar». Es
  /// idempotente; una foto ya vinculada no se descarta.
  Future<void> discard({required String photoId});

  /// `accion: "reemplazar"`. La foto [newPhotoId] toma el lugar de [photoId] en
  /// el reporte [reportLocalId], sin constancia. Es idempotente y sirve en
  /// cualquier orden respecto de la subida y de la llegada del reporte.
  Future<ReplaceState> replace({
    required String photoId,
    required String newPhotoId,
    required String reportLocalId,
  });
}

/// Hace la llamada HTTP a la Edge Function y devuelve su cuerpo. Es lo único
/// que toca la red de [SupabaseSignUploadApi]: `.fromClient` lo arma con el
/// cliente real y los tests, con uno falso.
typedef FunctionInvoker =
    Future<Object?> Function(String function, Map<String, Object?> body);

/// [SignUploadApi] sobre las Edge Functions de Supabase.
final class SupabaseSignUploadApi implements SignUploadApi {
  SupabaseSignUploadApi({required FunctionInvoker invoke}) : _invoke = invoke;

  factory SupabaseSignUploadApi.fromClient(SupabaseClient client) =>
      SupabaseSignUploadApi(
        invoke: (function, body) async {
          try {
            final response = await client.functions.invoke(
              function,
              body: body,
            );
            return response.data;
          } on FunctionsFetchException catch (e) {
            // La llamada no llegó al servidor (sin red, DNS, conexión cortada):
            // no hubo respuesta. Es falla de red, no una respuesta con estado.
            throw SignUploadException(
              status: SignUploadException.noResponseStatus,
              code: 'sin_conexion',
              message: '${e.details}',
            );
          } on FunctionException catch (e) {
            throw SignUploadException(
              status: e.status,
              code: _field(e.details, 'codigo'),
              message: _field(e.details, 'mensaje'),
              retryAfter: _retryAfter(e.details),
            );
          }
        },
      );

  final FunctionInvoker _invoke;

  static const String functionName = 'sign-upload';

  @override
  Future<SignUploadReply> requestUpload({
    required String photoId,
    required String reportLocalId,
    required int bytes,
    required String mimeType,
  }) async {
    final body = _asMap(
      await _invoke(functionName, {
        'accion': 'subir',
        'foto_id': photoId,
        'reporte_local_id': reportLocalId,
        'bytes': bytes,
        'tipo': mimeType,
      }),
    );
    switch (body['estado']) {
      case 'ya_subida':
        return const SignUploadAlreadyUploaded();
      case 'subir':
        final url = body['url'];
        final uri = url is String ? Uri.tryParse(url) : null;
        if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
          throw const SignUploadException(
            status: 200,
            code: 'respuesta_invalida',
          );
        }
        final rawHeaders = body['encabezados'];
        final expires = body['vence_en'];
        return SignUploadUpload(
          url: uri,
          headers: {
            if (rawHeaders is Map)
              for (final entry in rawHeaders.entries)
                if (entry.value != null)
                  entry.key.toString(): entry.value.toString(),
          },
          expiresAt: expires is String ? DateTime.tryParse(expires) : null,
          missing: body['motivo'] == 'faltante',
        );
    }
    throw const SignUploadException(status: 200, code: 'respuesta_invalida');
  }

  @override
  Future<ConfirmedState> confirm({required String photoId}) async {
    final body = _asMap(
      await _invoke(functionName, {'accion': 'confirmar', 'foto_id': photoId}),
    );
    for (final state in ConfirmedState.values) {
      if (body['estado'] == state.wireName) return state;
    }
    throw const SignUploadException(status: 200, code: 'respuesta_invalida');
  }

  @override
  Future<void> discard({required String photoId}) async {
    final body = _asMap(
      await _invoke(functionName, {'accion': 'descartar', 'foto_id': photoId}),
    );
    // `descartada`, o `vinculada` si la foto ya había llegado: en los dos casos
    // el servidor ya decidió y no hay nada más que hacer.
    if (body['estado'] is! String) {
      throw const SignUploadException(status: 200, code: 'respuesta_invalida');
    }
  }

  @override
  Future<ReplaceState> replace({
    required String photoId,
    required String newPhotoId,
    required String reportLocalId,
  }) async {
    final body = _asMap(
      await _invoke(functionName, {
        'accion': 'reemplazar',
        'foto_id': photoId,
        'foto_id_nueva': newPhotoId,
        'reporte_local_id': reportLocalId,
      }),
    );
    for (final state in ReplaceState.values) {
      if (body['estado'] == state.wireName) return state;
    }
    throw const SignUploadException(status: 200, code: 'respuesta_invalida');
  }

  static Map<Object?, Object?> _asMap(Object? data) {
    if (data is Map) return data;
    throw const SignUploadException(status: 200, code: 'respuesta_invalida');
  }

  static String? _field(Object? details, String key) {
    if (details is Map && details[key] is String) {
      return details[key] as String;
    }
    return null;
  }

  static Duration? _retryAfter(Object? details) {
    if (details is! Map) return null;
    final seconds = details['retry_after'];
    if (seconds is num && seconds > 0) {
      return Duration(seconds: seconds.ceil());
    }
    return null;
  }
}
