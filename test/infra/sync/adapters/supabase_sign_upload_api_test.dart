// test/infra/sync/adapters/supabase_sign_upload_api_test.dart
//
// SYNC-23 (mobile#67): el cliente real de `sign-upload` traduce lo que lanza
// el SDK. Sin red, `functions_client` lanza FunctionsFetchException (estado
// 0): tiene que salir como falla de red, no como un estado HTTP.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_client.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_failure_classifier.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sync_engine/sync_engine.dart';

class _MockClient extends Mock implements SupabaseClient {}

class _MockFunctions extends Mock implements FunctionsClient {}

void main() {
  late _MockClient client;
  late _MockFunctions functions;

  setUp(() {
    client = _MockClient();
    functions = _MockFunctions();
    when(() => client.functions).thenReturn(functions);
  });

  void failWith(Object error) => when(
    () => functions.invoke(
      any(),
      body: any(named: 'body'),
    ),
  ).thenThrow(error);

  Future<Object> capture() async {
    try {
      await SupabaseSignUploadApi.fromClient(client).requestUpload(
        photoId: 'f',
        reportLocalId: 'r',
        bytes: 10,
        mimeType: 'image/jpeg',
      );
    } on Object catch (e) {
      return e;
    }
    fail('tenía que fallar');
  }

  test('sin red (FunctionsFetchException) es falla de red y corta el ciclo',
      () async {
    failWith(
      const FunctionsFetchException(details: SocketException('sin red')),
    );

    final error = await capture();

    expect(error, isA<SignUploadException>());
    final result = classifySignUploadError(
      error as SignUploadException,
      hasSession: true,
    );
    expect(result, isA<JobRetry>());
    expect((result as JobRetry).networkDown, isTrue);
  });

  test('un error HTTP del servidor conserva su estado y su código', () async {
    failWith(
      const FunctionsHttpException(
        status: 429,
        details: {'codigo': 'limite', 'retry_after': 12},
      ),
    );

    final error = await capture() as SignUploadException;

    expect(error.status, 429);
    expect(error.code, 'limite');
    expect(error.retryAfter, const Duration(seconds: 12));
  });
}
