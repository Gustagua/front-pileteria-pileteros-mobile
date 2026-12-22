import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/services/photo_url_signer.dart';

/// Pide el link de cada foto a la Edge Function `sign-read` de
/// backend-supabase (contrato en `docs/sign-read.md`): `POST {id}` →
/// `200 {url, expires_at}`; los errores traen `{codigo, mensaje,
/// reintentable}`. El JWT de la sesión lo manda el cliente de Supabase.
///
/// No reintenta ni guarda nada: eso es de `ReportPhotoLoader`.
class SignReadPhotoUrlSigner implements PhotoUrlSigner {
  SignReadPhotoUrlSigner({
    required FunctionsClient Function() functions,
    this.timeout = const Duration(seconds: 30),
  }) : _functions = functions;

  static const String functionName = 'sign-read';

  /// Se lee en cada pedido: Supabase puede no estar listo al construir.
  final FunctionsClient Function() _functions;
  final Duration timeout;

  @override
  Future<SignedPhotoUrl> sign(int photoId) async {
    final FunctionResponse response;
    try {
      response = await _functions()
          .invoke(functionName, body: {'id': photoId})
          .timeout(timeout);
    } on FunctionException catch (e) {
      throw _fromError(e);
    } on Object {
      // Sin red, DNS, TLS o el servidor no contestó a tiempo.
      throw const PhotoUrlException('sin_conexion', retryable: true);
    }

    final json = _asMap(response.data);
    final url = json?['url'];
    if (url is! String || url.isEmpty) {
      throw PhotoUrlException(
        'respuesta_invalida',
        status: response.status,
        retryable: true,
      );
    }
    final expires = json?['expires_at'];
    return SignedPhotoUrl(
      url: url,
      expiresAt: expires is String ? DateTime.tryParse(expires) : null,
    );
  }

  PhotoUrlException _fromError(FunctionException e) {
    final json = _asMap(e.details);
    final code = json?['codigo'];
    if (code is String) {
      return PhotoUrlException(
        code,
        status: e.status,
        retryable: json?['reintentable'] == true,
      );
    }
    // Sin el cuerpo del contrato (p. ej. un 502 del gateway): solo un 4xx es
    // definitivo.
    return PhotoUrlException(
      e.status == 403 ? 'sin_acceso' : 'error_http',
      status: e.status,
      retryable: e.status >= 500 || e.status == 408 || e.status == 429,
    );
  }

  Map<String, dynamic>? _asMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}
