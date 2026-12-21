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

  group('[AUTH] Worker token viejo (SYNC-27: el cliente ya no lo usa)', () {
    // Lo que dejaba una versión anterior en el box. El código ya no lo escribe
    // ni lo lee: estas claves solo existen para poder borrarlas.
    Future<void> seedLegacyWorkerToken() async {
      await WorkerAuthStorage.initialize();
      final box = Hive.box<dynamic>('worker_auth');
      await box.put('worker_token', 'wt_plaintext_abc');
      await box.put(
        'worker_token_expires_at',
        DateTime.now().add(const Duration(days: 90)).toIso8601String(),
      );
    }

    bool hasLegacyKeys() {
      final box = Hive.box<dynamic>('worker_auth');
      return box.containsKey('worker_token') ||
          box.containsKey('worker_token_expires_at');
    }

    Future<void> saveCreds() => WorkerAuthStorage.saveCredentials(
          accessToken: 'a',
          refreshToken: 'r',
          userId: 'u',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
          supabaseUrl: 'http://x',
          supabaseAnonKey: 'k',
        );

    test('purgeLegacyWorkerToken borra el token y preserva las credenciales',
        () async {
      await saveCreds();
      await seedLegacyWorkerToken();
      expect(hasLegacyKeys(), isTrue);

      await WorkerAuthStorage.purgeLegacyWorkerToken();

      expect(hasLegacyKeys(), isFalse);
      final creds = await WorkerAuthStorage.getCredentials();
      expect(creds, isNotNull);
      expect(creds!.userId, 'u');
    });

    test('purgeLegacyWorkerToken sin nada guardado no hace nada', () async {
      await saveCreds();

      await WorkerAuthStorage.purgeLegacyWorkerToken();
      await WorkerAuthStorage.purgeLegacyWorkerToken();

      expect(await WorkerAuthStorage.getCredentials(), isNotNull);
    });

    test('un login nuevo (saveCredentials) no deja el token viejo', () async {
      await seedLegacyWorkerToken();

      await saveCreds();

      expect(hasLegacyKeys(), isFalse);
    });

    test('clearCredentials también lo borra', () async {
      await saveCreds();
      await seedLegacyWorkerToken();

      await WorkerAuthStorage.clearCredentials();

      expect(await WorkerAuthStorage.getCredentials(), isNull);
      expect(hasLegacyKeys(), isFalse);
    });
  });
}
