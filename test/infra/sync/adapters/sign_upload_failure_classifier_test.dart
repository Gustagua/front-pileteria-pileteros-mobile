// test/infra/sync/adapters/sign_upload_failure_classifier_test.dart
//
// SYNC-23 (mobile#67): la tabla de `docs/contrato-sync.md` §4 fila por fila.
// Se clasifica por código, nunca por texto (D-04, D-09).

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_client.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_failure_classifier.dart';
import 'package:http/http.dart' as http;
import 'package:sync_engine/sync_engine.dart';

SignUploadException _error(int status, [String? code, Duration? retryAfter]) =>
    SignUploadException(status: status, code: code, retryAfter: retryAfter);

JobResult _classify(
  SignUploadException e, {
  bool hasSession = true,
  bool repeated = false,
  void Function(SignUploadException)? onDenied,
}) => classifySignUploadError(
  e,
  hasSession: hasSession,
  sizeMismatchRepeated: repeated,
  onPermissionDenied: onDenied,
);

void main() {
  group('sign-upload: errores del servidor', () {
    test('sin_sesion (401): sin sesión, sin tocar al trabajo', () {
      expect(_classify(_error(401, 'sin_sesion')), isA<JobNeedsSession>());
      // También por estado, si el cuerpo no trae el código.
      expect(_classify(_error(401)), isA<JobNeedsSession>());
    });

    test('limite (429): frenar con lo que pidió el servidor', () {
      final result = _classify(
        _error(429, 'limite', const Duration(seconds: 90)),
      );

      expect(result, isA<JobThrottled>());
      expect((result as JobThrottled).retryAfter, const Duration(seconds: 90));
      expect(_classify(_error(429)), isA<JobThrottled>());
    });

    test('los que el servidor nunca va a aceptar son inválidos y visibles', () {
      final cases = {
        'tipo_no_permitido': 415,
        'valor_fuera_de_rango': 422,
        'dato_repetido': 409,
        'foto_descartada': 409,
        'cuenta_desactivada': 403,
      };
      for (final entry in cases.entries) {
        final result = _classify(_error(entry.value, entry.key));
        expect(result, isA<JobInvalid>(), reason: entry.key);
        expect((result as JobInvalid).error.code, entry.key);
        expect(result.error.message, isNotEmpty);
      }
    });

    test('los pasajeros se reintentan', () {
      for (final entry in {
        'almacenamiento_no_disponible': 503,
        'error_interno': 500,
        'no_encontrada': 404,
      }.entries) {
        final result = _classify(_error(entry.value, entry.key));
        expect(result, isA<JobRetry>(), reason: entry.key);
        expect((result as JobRetry).error.code, entry.key);
        expect(result.networkDown, isFalse);
      }
    });

    test('tamano_no_coincide: se reintenta una vez; si se repite, inválido', () {
      final first = _classify(_error(409, 'tamano_no_coincide'));
      final second = _classify(_error(409, 'tamano_no_coincide'), repeated: true);

      expect(first, isA<JobRetry>());
      expect((first as JobRetry).error.code, sizeMismatchCode);
      expect(second, isA<JobInvalid>());
    });

    test('403 con la sesión válida: inválido e informado', () {
      SignUploadException? informed;

      final result = _classify(_error(403), onDenied: (e) => informed = e);

      expect(result, isA<JobInvalid>());
      expect(informed?.status, 403);
    });

    test('403 sin sesión: se pide iniciar sesión, no se da por inválida', () {
      expect(_classify(_error(403), hasSession: false), isA<JobNeedsSession>());
    });

    test('5xx sin código: se reintenta', () {
      expect(_classify(_error(502)), isA<JobRetry>());
      expect(_classify(_error(500)), isA<JobRetry>());
    });

    test('un código que el contrato no lista se reintenta (no se abandona)', () {
      final result = _classify(_error(409, 'codigo_del_futuro'));

      expect(result, isA<JobRetry>());
      expect((result as JobRetry).error.code, 'codigo_del_futuro');
    });

    test('el texto del mensaje no decide nada', () {
      const error = SignUploadException(
        status: 500,
        code: 'error_interno',
        message: 'sin_sesion expired signature tipo_no_permitido',
      );

      expect(_classify(error), isA<JobRetry>());
    });
  });

  group('red y tiempo', () {
    test('sin respuesta del servidor (estado 0 del SDK): reintentar y cortar '
        'el ciclo', () {
      final result = _classify(_error(0, 'sin_conexion'));

      expect(result, isA<JobRetry>());
      expect((result as JobRetry).networkDown, isTrue);
      expect(result.error.code, 'sin_conexion');
    });

    test('sin respuesta o tiempo agotado: reintentar y cortar el ciclo', () {
      for (final error in <Object>[
        TimeoutException('x'),
        const SocketException('sin red'),
        const HttpException('cortada'),
        http.ClientException('sin red'),
        const HandshakeException('tls'),
      ]) {
        final result = classifyNetworkError(error);
        expect(result, isNotNull, reason: '$error');
        expect(result!.networkDown, isTrue, reason: '$error');
      }
    });

    test('lo que no es de red no se clasifica', () {
      expect(classifyNetworkError(StateError('bug')), isNull);
      expect(classifyNetworkError(const FileSystemException('x')), isNull);
    });
  });

  group('PUT al almacenamiento', () {
    test('2xx y 412 («ya existe») siguen a confirmar', () {
      for (final status in [200, 201, 204, 412]) {
        expect(classifyPutStatus(status), isNull, reason: '$status');
      }
    });

    test('403 es firma vencida: reintentar pidiendo una firma nueva', () {
      final result = classifyPutStatus(403);

      expect(result, isA<JobRetry>());
      expect((result as JobRetry).error.code, 'firma_vencida');
      expect(result.networkDown, isFalse);
    });

    test('cualquier otra respuesta se reintenta, no se interpreta', () {
      for (final status in [400, 404, 408, 409, 429, 500, 503]) {
        final result = classifyPutStatus(status);
        expect(result, isA<JobRetry>(), reason: '$status');
        expect((result as JobRetry).error.code, 'subida_http_$status');
      }
    });
  });
}
