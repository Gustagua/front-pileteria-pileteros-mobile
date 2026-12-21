// test/infra/auth/sin_worker_token_test.dart
//
// SYNC-27 (D-11): el cliente ya no llama a `issue-worker-token` ni a
// `exchange-worker-token`. La sesión la renueva solo el SDK.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ningún archivo de lib/ usa el worker token', () {
    final forbidden = RegExp(
      r'issue-worker-token|exchange-worker-token|WorkerTokenClient|'
      r'WorkerTokenException|WorkerAccessToken|issueWorkerToken|'
      r'exchangeWorkerToken|saveWorkerToken|getWorkerToken|clearWorkerToken',
    );
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (forbidden.hasMatch(entity.readAsStringSync())) {
        offenders.add(entity.path);
      }
    }
    expect(offenders, isEmpty);
  });

  test('la repo de auth no escribe cabeceras del cliente (mapa de solo '
      'lectura) ni programa renovaciones propias', () {
    final code = File(
      'lib/data/repositories/auth_repository_impl.dart',
    ).readAsStringSync();

    expect(code.contains(".headers['Authorization']"), isFalse);
    expect(code.contains('Timer('), isFalse);
  });
}
