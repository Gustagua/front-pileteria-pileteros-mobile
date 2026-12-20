// test/infra/storage/worker_supabase_client_test.dart
//
// SYNC-07 (D-11): el worker no es dueño de la sesión. Usa el token de acceso
// que la app dejó; si venció, no sube; y nunca llama a `setSession` ni a
// `refreshSession` (el token de renovación se usa una sola vez: si el worker lo
// rotara, la app quedaría con uno viejo y el servidor revocaría la sesión).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/worker_auth_storage.dart';
import 'package:gpg/infra/storage/worker_supabase_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

WorkerAuthCredentials _creds({
  String? accessToken = 'jwt-vigente',
  DateTime? expiresAt,
}) => WorkerAuthCredentials(
  accessToken: accessToken,
  refreshToken: 'refresh-de-la-app',
  userId: 'u1',
  expiresAt: expiresAt,
  supabaseUrl: 'http://localhost:54321',
  supabaseAnonKey: 'anon',
);

void main() {
  final now = DateTime(2026, 12, 20, 12);

  Future<WorkerInitResult> init(
    WorkerAuthCredentials? creds, {
    WorkerClientFactory? factory,
  }) => WorkerSupabaseClient.initialize(
    readCredentials: () async => creds,
    clientFactory: factory,
    now: () => now,
  );

  tearDown(() async {
    await WorkerSupabaseClient.close();
  });

  group('inicialización del cliente del worker', () {
    test('sin credenciales: noCredentials', () async {
      final result = await init(null);

      expect(result, isA<WorkerInitFailure>());
      expect(
        (result as WorkerInitFailure).reason,
        WorkerInitFailureReason.noCredentials,
      );
    });

    test('token vigente: arma el cliente con ese token, tal cual', () async {
      String? received;
      final result = await init(
        _creds(expiresAt: now.add(const Duration(minutes: 40))),
        factory: (url, anonKey, accessToken) {
          final client = SupabaseClient(url, anonKey, accessToken: accessToken);
          accessToken().then((t) => received = t);
          return client;
        },
      );
      await Future<void>.delayed(Duration.zero);

      expect(result, isA<WorkerInitSuccess>());
      expect(received, 'jwt-vigente');
    });

    test('el cliente del worker no tiene cliente de auth: no puede renovar ni '
        'restaurar la sesión', () async {
      final result = await init(
        _creds(expiresAt: now.add(const Duration(minutes: 40))),
        factory: (url, anonKey, accessToken) =>
            SupabaseClient(url, anonKey, accessToken: accessToken),
      );

      final client = (result as WorkerInitSuccess).client;
      expect(() => client.auth, throwsA(isA<AuthException>()));
    });

    test(
      'token vencido: accessTokenExpired y no arma ningún cliente',
      () async {
        var built = false;
        final result = await init(
          _creds(expiresAt: now.subtract(const Duration(minutes: 1))),
          factory: (u, k, t) {
            built = true;
            return SupabaseClient(u, k, accessToken: t);
          },
        );

        expect(
          (result as WorkerInitFailure).reason,
          WorkerInitFailureReason.accessTokenExpired,
        );
        expect(built, isFalse);
      },
    );

    test('token que vence dentro del margen: se considera vencido', () async {
      final result = await init(
        _creds(
          expiresAt: now.add(
            WorkerSupabaseClient.expiryMargin - const Duration(seconds: 1),
          ),
        ),
      );

      expect(
        (result as WorkerInitFailure).reason,
        WorkerInitFailureReason.accessTokenExpired,
      );
    });

    test('sin token de acceso o sin fecha de vencimiento: vencido', () async {
      final sinToken = await init(_creds(accessToken: null, expiresAt: now));
      final sinFecha = await init(_creds());

      expect(
        (sinToken as WorkerInitFailure).reason,
        WorkerInitFailureReason.accessTokenExpired,
      );
      expect(
        (sinFecha as WorkerInitFailure).reason,
        WorkerInitFailureReason.accessTokenExpired,
      );
    });

    test(
      'si leer las credenciales falla: credentialsUnreadable (se reintenta)',
      () async {
        final result = await WorkerSupabaseClient.initialize(
          readCredentials: () async => throw const FileSystemException('hive'),
        );

        expect(
          (result as WorkerInitFailure).reason,
          WorkerInitFailureReason.credentialsUnreadable,
        );
      },
    );
  });

  group('el camino del worker no renueva la sesión', () {
    // Ningún archivo que corre en el worker puede llamar a estas funciones.
    // Se mira el código sin comentarios.
    final forbidden = RegExp(
      r'\b(setSession|refreshSession|recoverSession)\s*\(',
    );

    String code(String path) => File(
      path,
    ).readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');

    for (final path in const [
      'lib/infra/storage/worker_supabase_client.dart',
      'lib/infra/sync/background_sync_service.dart',
      'lib/infra/sync/queue/base_queue_processor.dart',
      'lib/infra/sync/queue/queue_orchestrator.dart',
      'lib/infra/sync/sync_trigger.dart',
    ]) {
      test('$path no llama a setSession ni a refreshSession', () {
        expect(forbidden.hasMatch(code(path)), isFalse);
      });
    }

    test('el worker no importa el canje de «worker token»', () {
      expect(
        code(
          'lib/infra/storage/worker_supabase_client.dart',
        ).contains('exchangeWorkerToken'),
        isFalse,
      );
    });
  });
}
