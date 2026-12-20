// test/infra/auth/auth_error_classifier_test.dart
//
// SYNC-06 (D-30): «no pude preguntar» no es «me dijeron que no».

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/auth/auth_error_classifier.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('isNetworkAuthFailure', () {
    test('sin red, timeout y servidor caído NO son un rechazo', () {
      expect(isNetworkAuthFailure(AuthRetryableFetchException()), isTrue);
      expect(
        isNetworkAuthFailure(
          AuthRetryableFetchException(message: 'caído', statusCode: '502'),
        ),
        isTrue,
      );
      expect(
        isNetworkAuthFailure(
          AuthUnknownException(message: 'html', originalError: 'x'),
        ),
        isTrue,
      );
      expect(isNetworkAuthFailure(const SocketException('sin red')), isTrue);
      expect(isNetworkAuthFailure(TimeoutException('lento')), isTrue);
      expect(isNetworkAuthFailure(http.ClientException('cortado')), isTrue);
    });

    test('una respuesta real del servidor SÍ es un rechazo', () {
      expect(
        isNetworkAuthFailure(
          const AuthApiException('Invalid Refresh Token', statusCode: '400'),
        ),
        isFalse,
      );
      expect(
        isNetworkAuthFailure(const AuthApiException('no', statusCode: '401')),
        isFalse,
      );
      expect(isNetworkAuthFailure(const AuthException('JWT expired')), isFalse);
    });

    test(
      'isExplicitAuthRejection: solo un AuthApiException cierra la sesión',
      () {
        expect(
          isExplicitAuthRejection(
            const AuthApiException('Invalid Refresh Token', statusCode: '400'),
          ),
          isTrue,
        );
        // El SDK sin sesión en memoria (arranque en frío sin señal) no es un
        // rechazo: no se pudo preguntar.
        expect(isExplicitAuthRejection(AuthSessionMissingException()), isFalse);
        expect(isExplicitAuthRejection(AuthRetryableFetchException()), isFalse);
        expect(
          isExplicitAuthRejection(const AuthException('Session expired.')),
          isFalse,
        );
        expect(isExplicitAuthRejection(const SocketException('x')), isFalse);
      },
    );

    test('un error que no es de red ni de auth no se toma por red', () {
      expect(isNetworkAuthFailure(StateError('x')), isFalse);
    });
  });
}
