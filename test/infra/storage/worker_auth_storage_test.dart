// test/infra/storage/worker_auth_storage_test.dart
//
// Tests para WorkerAuthStorage - Autenticación en background workers.
// Verifica cambio de usuario, persistencia de credenciales y limpieza.

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:gpg/infra/storage/worker_auth_storage.dart';

void main() {
  setUpAll(() async {
    // Inicializar Hive en modo test
    Hive.init('./test_hive');
  });

  tearDown(() async {
    // Limpiar credenciales después de cada test
    await WorkerAuthStorage.clearCredentials();
    await WorkerAuthStorage.close();
  });

  tearDownAll(() async {
    await Hive.deleteFromDisk();
  });

  group('[AUTH] Almacenamiento de credenciales', () {
    test('saveCredentials guarda todas las credenciales correctamente', () async {
      // Arrange
      final expiresAt = DateTime.now().add(const Duration(hours: 1));

      // Act
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'access_token_123',
        refreshToken: 'refresh_token_456',
        userId: 'user_abc',
        expiresAt: expiresAt,
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'anon_key_xyz',
      );

      // Assert
      final creds = await WorkerAuthStorage.getCredentials();
      expect(creds, isNotNull);
      expect(creds!.accessToken, equals('access_token_123'));
      expect(creds.refreshToken, equals('refresh_token_456'));
      expect(creds.userId, equals('user_abc'));
      expect(creds.supabaseUrl, equals('http://localhost:54321'));
      expect(creds.supabaseAnonKey, equals('anon_key_xyz'));
    });

    test('hasCredentials retorna true si hay credenciales guardadas', () async {
      // Arrange
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'token',
        refreshToken: 'refresh',
        userId: 'user',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Act & Assert
      expect(await WorkerAuthStorage.hasCredentials(), isTrue);
    });

    test('hasCredentials retorna false si no hay credenciales', () async {
      // Act & Assert
      expect(await WorkerAuthStorage.hasCredentials(), isFalse);
    });

    test('getCredentials retorna null si no hay credenciales', () async {
      // Act
      final creds = await WorkerAuthStorage.getCredentials();

      // Assert
      expect(creds, isNull);
    });
  });

  group('[AUTH] Cambio de usuario', () {
    test('saveCredentials sobrescribe credenciales de usuario anterior', () async {
      // Arrange - Login usuario 1
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'token_user1',
        refreshToken: 'refresh_user1',
        userId: 'user_1',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Act - Login usuario 2 (cambio de cuenta)
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'token_user2',
        refreshToken: 'refresh_user2',
        userId: 'user_2',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Assert - Solo deben estar las credenciales del usuario 2
      final creds = await WorkerAuthStorage.getCredentials();
      expect(creds!.userId, equals('user_2'));
      expect(creds.accessToken, equals('token_user2'));
      expect(creds.refreshToken, equals('refresh_user2'));
    });

    test('clearCredentials elimina credenciales para logout', () async {
      // Arrange
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'token',
        refreshToken: 'refresh',
        userId: 'user',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Act
      await WorkerAuthStorage.clearCredentials();

      // Assert
      expect(await WorkerAuthStorage.hasCredentials(), isFalse);
      expect(await WorkerAuthStorage.getCredentials(), isNull);
    });

    test('cambio de usuario preserva configuración de Supabase si es la misma', () async {
      // Arrange - Login usuario 1
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'token_user1',
        refreshToken: 'refresh_user1',
        userId: 'user_1',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://production.supabase.co',
        supabaseAnonKey: 'prod_key',
      );

      // Act - Login usuario 2 en mismo entorno
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'token_user2',
        refreshToken: 'refresh_user2',
        userId: 'user_2',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://production.supabase.co',
        supabaseAnonKey: 'prod_key',
      );

      // Assert
      final creds = await WorkerAuthStorage.getCredentials();
      expect(creds!.supabaseUrl, equals('http://production.supabase.co'));
      expect(creds.supabaseAnonKey, equals('prod_key'));
    });
  });

  group('[AUTH] Expiración de tokens', () {
    test('isExpired retorna true si token expiró', () async {
      // Arrange - Token expirado hace 1 hora
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'expired_token',
        refreshToken: 'refresh',
        userId: 'user',
        expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Act
      final creds = await WorkerAuthStorage.getCredentials();

      // Assert
      expect(creds!.isExpired, isTrue);
      expect(creds.hasValidAccessToken, isFalse);
    });

    test('isExpired retorna true si token expira en menos de 5 minutos', () async {
      // Arrange - Token que expira en 3 minutos (margen de seguridad de 5 min)
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'almost_expired_token',
        refreshToken: 'refresh',
        userId: 'user',
        expiresAt: DateTime.now().add(const Duration(minutes: 3)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Act
      final creds = await WorkerAuthStorage.getCredentials();

      // Assert
      expect(creds!.isExpired, isTrue);
    });

    test('isExpired retorna false si token es válido', () async {
      // Arrange - Token válido por 1 hora
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'valid_token',
        refreshToken: 'refresh',
        userId: 'user',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Act
      final creds = await WorkerAuthStorage.getCredentials();

      // Assert
      expect(creds!.isExpired, isFalse);
      expect(creds.hasValidAccessToken, isTrue);
    });

    test('updateTokens actualiza solo tokens sin cambiar userId', () async {
      // Arrange
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'old_token',
        refreshToken: 'old_refresh',
        userId: 'user_123',
        expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Act - Refresh token
      final newExpiry = DateTime.now().add(const Duration(hours: 1));
      await WorkerAuthStorage.updateTokens(
        accessToken: 'new_token',
        refreshToken: 'new_refresh',
        expiresAt: newExpiry,
      );

      // Assert
      final creds = await WorkerAuthStorage.getCredentials();
      expect(creds!.accessToken, equals('new_token'));
      expect(creds.refreshToken, equals('new_refresh'));
      expect(creds.userId, equals('user_123')); // No cambió
      expect(creds.isExpired, isFalse);
    });
  });

  group('[AUTH] Persistencia entre sesiones', () {
    test('credenciales persisten después de close y reopen', () async {
      // Arrange
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'persistent_token',
        refreshToken: 'persistent_refresh',
        userId: 'persistent_user',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://localhost:54321',
        supabaseAnonKey: 'key',
      );

      // Act - Cerrar y volver a abrir (simula reinicio de app)
      await WorkerAuthStorage.close();

      // Debe poder leer las credenciales de nuevo
      final creds = await WorkerAuthStorage.getCredentials();

      // Assert
      expect(creds, isNotNull);
      expect(creds!.userId, equals('persistent_user'));
    });
  });

  group('[AUTH] Worker token (dedicated)', () {
    test('saveWorkerToken / getWorkerToken roundtrip', () async {
      final expiresAt = DateTime.now().add(const Duration(days: 90));

      await WorkerAuthStorage.saveWorkerToken(
        workerToken: 'wt_plaintext_abc',
        expiresAt: expiresAt,
      );

      final stored = await WorkerAuthStorage.getWorkerToken();
      expect(stored, isNotNull);
      expect(stored!.token, 'wt_plaintext_abc');
      expect(
        stored.expiresAt.toIso8601String(),
        expiresAt.toIso8601String(),
      );
    });

    test('getWorkerToken retorna null si no hay token guardado', () async {
      final stored = await WorkerAuthStorage.getWorkerToken();
      expect(stored, isNull);
    });

    test('isExpired considera margen de 1 día', () async {
      // Token expira en 12 horas → ya considerado expirado (margen 1 día).
      await WorkerAuthStorage.saveWorkerToken(
        workerToken: 'wt',
        expiresAt: DateTime.now().add(const Duration(hours: 12)),
      );
      final stored = await WorkerAuthStorage.getWorkerToken();
      expect(stored!.isExpired, isTrue);
    });

    test('clearWorkerToken solo borra el worker token, preserva credentials',
        () async {
      // Guardar credentials + worker token.
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'u',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://x',
        supabaseAnonKey: 'k',
      );
      await WorkerAuthStorage.saveWorkerToken(
        workerToken: 'wt',
        expiresAt: DateTime.now().add(const Duration(days: 90)),
      );

      // Limpiar solo el worker token.
      await WorkerAuthStorage.clearWorkerToken();

      expect(await WorkerAuthStorage.getWorkerToken(), isNull);
      // Las credentials deben seguir presentes.
      final creds = await WorkerAuthStorage.getCredentials();
      expect(creds, isNotNull);
      expect(creds!.userId, 'u');
    });

    test('clearCredentials borra TODO incluyendo worker token', () async {
      await WorkerAuthStorage.saveCredentials(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'u',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        supabaseUrl: 'http://x',
        supabaseAnonKey: 'k',
      );
      await WorkerAuthStorage.saveWorkerToken(
        workerToken: 'wt',
        expiresAt: DateTime.now().add(const Duration(days: 90)),
      );

      await WorkerAuthStorage.clearCredentials();

      expect(await WorkerAuthStorage.getCredentials(), isNull);
      expect(await WorkerAuthStorage.getWorkerToken(), isNull);
    });
  });
}
