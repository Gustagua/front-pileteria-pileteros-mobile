// El contrato de `sign-read` (backend-supabase docs/sign-read.md) contra un
// servidor falso.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/services/photo_url_signer.dart';
import 'package:gpg/infra/edge_functions/sign_read_photo_url_signer.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Functions extends Mock implements FunctionsClient {}

void main() {
  late _Functions functions;
  late SignReadPhotoUrlSigner signer;

  setUp(() {
    functions = _Functions();
    signer = SignReadPhotoUrlSigner(
      functions: () => functions,
      timeout: const Duration(milliseconds: 50),
    );
  });

  void answers(Future<FunctionResponse> Function() response) => when(
    () => functions.invoke(any(), body: any(named: 'body')),
  ).thenAnswer((_) => response());

  void fails(int status, Object? details) => answers(
    () async => throw FunctionException(status: status, details: details),
  );

  Future<PhotoUrlException> error() async {
    try {
      await signer.sign(7);
    } on PhotoUrlException catch (e) {
      return e;
    }
    fail('tenía que fallar');
  }

  test(
    'pide con el id (nunca una URL) y devuelve el link y su vencimiento',
    () async {
      answers(
        () async => const FunctionResponse(
          status: 200,
          data: {
            'url': 'https://f.test/a?x=1',
            'expires_at': '2026-12-22T12:05:00.000Z',
          },
        ),
      );

      final link = await signer.sign(7);

      expect(link.url, 'https://f.test/a?x=1');
      expect(link.expiresAt, DateTime.utc(2026, 12, 22, 12, 5));
      verify(() => functions.invoke('sign-read', body: {'id': 7})).called(1);
    },
  );

  test('403 sin_acceso: no se reintenta', () async {
    fails(403, {'codigo': 'sin_acceso', 'mensaje': 'x', 'reintentable': false});
    final e = await error();
    expect((e.code, e.status, e.retryable), ('sin_acceso', 403, false));
  });

  test('503: se puede reintentar', () async {
    fails(503, {
      'codigo': 'almacenamiento_no_disponible',
      'reintentable': true,
    });
    expect((await error()).retryable, isTrue);
  });

  test(
    'error sin el cuerpo del contrato: se clasifica por el estado',
    () async {
      fails(403, 'Forbidden');
      var e = await error();
      expect((e.code, e.retryable), ('sin_acceso', false));
      fails(502, '<html>');
      e = await error();
      expect((e.code, e.retryable), ('error_http', true));
    },
  );

  test('sin red: sin_conexion y se puede reintentar', () async {
    answers(() async => throw Exception('SocketException: host'));
    final e = await error();
    expect((e.code, e.retryable), ('sin_conexion', true));
  });

  test('el servidor no contesta: no queda colgado', () async {
    answers(() => Completer<FunctionResponse>().future);
    expect((await error()).code, 'sin_conexion');
  });

  test('respuesta sin url', () async {
    answers(
      () async => const FunctionResponse(status: 200, data: {}),
    );
    expect((await error()).code, 'respuesta_invalida');
  });
}
