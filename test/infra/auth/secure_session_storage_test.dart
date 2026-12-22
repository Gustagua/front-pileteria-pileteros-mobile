// test/infra/auth/secure_session_storage_test.dart
//
// mobile#134: la sesión del SDK va al almacenamiento seguro. La copia en claro
// de la versión anterior se borra solo cuando la nueva se pudo leer, y si algo
// falla la sesión no se pierde.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/auth/secure_session_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_secure_storage.dart';

const _key = 'sb-proyecto-auth-token';

void main() {
  late FakeSecureStorage secure;

  Future<String?> plain() async =>
      (await SharedPreferences.getInstance()).getString(_key);

  SecureSessionStorage storage() =>
      SecureSessionStorage(persistSessionKey: _key, secureStorage: secure);

  void previousVersionLeft(String? session) {
    SharedPreferences.setMockInitialValues({
      _key: ?session,
      'otra_preferencia': true,
    });
  }

  setUp(() {
    secure = FakeSecureStorage();
    previousVersionLeft(null);
  });

  group('migración de la copia en claro', () {
    test('la pasa al almacenamiento seguro y borra solo esa clave', () async {
      previousVersionLeft('sesion-vieja');

      final s = storage();
      await s.initialize();

      expect(secure.values[_key], 'sesion-vieja');
      expect(await plain(), isNull);
      expect(await s.hasAccessToken(), isTrue);
      expect(await s.accessToken(), 'sesion-vieja');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('otra_preferencia'), isTrue);
    });

    for (final (name, break_) in <(String, void Function(FakeSecureStorage))>[
      ('no se puede escribir', (s) => s.failing.add('write')),
      ('no se puede leer', (s) => s.failing.add('read')),
      ('la escritura no queda', (s) => s.dropsWrites = true),
    ]) {
      test('si $name, sigue la copia anterior y reintenta después', () async {
        previousVersionLeft('sesion-vieja');
        break_(secure);

        await storage().initialize();
        expect(await storage().accessToken(), 'sesion-vieja');
        expect(await plain(), 'sesion-vieja');

        // Próximo arranque, con el almacenamiento sano.
        secure
          ..failing.clear()
          ..dropsWrites = false;
        await storage().initialize();
        expect(secure.values[_key], 'sesion-vieja');
        expect(await plain(), isNull);
      });
    }

    test(
      'con la migración pendiente, un token renovado no queda viejo',
      () async {
        previousVersionLeft('sesion-vieja');
        secure.failing.add('write');
        final s = storage();
        await s.initialize();

        await s.persistSession('sesion-renovada');
        expect(await plain(), 'sesion-renovada');
        expect(await s.accessToken(), 'sesion-renovada');

        secure.failing.clear();
        await s.persistSession('sesion-renovada-2');
        expect(secure.values[_key], 'sesion-renovada-2');
        expect(await plain(), isNull);
      },
    );
  });

  group('ya migrada', () {
    test('escribir no deja nada en SharedPreferences', () async {
      final s = storage();
      await s.persistSession('s1');

      expect(secure.values[_key], 's1');
      expect(await plain(), isNull);
      expect(await s.accessToken(), 's1');
    });

    test('si no se puede escribir, no cae a la copia en claro', () async {
      secure.failing.add('write');

      await expectLater(storage().persistSession('s1'), throwsStateError);
      expect(await plain(), isNull);
    });

    test('leer o inicializar no lanzan si el almacenamiento falla', () async {
      secure.failing.add('read');
      final s = storage();

      await s.initialize();
      expect(await s.hasAccessToken(), isFalse);
      expect(await s.accessToken(), isNull);
    });
  });

  group('cerrar sesión', () {
    test('borra las dos copias', () async {
      previousVersionLeft('sesion-vieja');
      secure.values[_key] = 'sesion-vieja';

      await storage().removePersistedSession();

      expect(secure.values, isEmpty);
      expect(await plain(), isNull);
    });

    test('borra la copia en claro aunque falle la segura', () async {
      previousVersionLeft('sesion-vieja');
      secure.failing.add('delete');

      await expectLater(storage().removePersistedSession(), throwsStateError);
      expect(await plain(), isNull);
    });
  });

  group('operaciones seguidas sin esperar', () {
    test('queda la última y sin copia en claro', () async {
      previousVersionLeft('s0');
      final s = storage();

      final pending = [s.persistSession('s1'), s.persistSession('s2')];
      await Future.wait(pending);

      expect(secure.values[_key], 's2');
      expect(await plain(), isNull);
    });

    test('guardar y cerrar sesión enseguida no deja nada', () async {
      final s = storage();

      final pending = [s.persistSession('s1'), s.removePersistedSession()];
      await Future.wait(pending);

      expect(secure.values, isEmpty);
      expect(await plain(), isNull);
    });

    test('una falla no traba las que siguen', () async {
      final s = storage();
      secure.failing.add('write');
      await expectLater(s.persistSession('s1'), throwsStateError);

      secure.failing.clear();
      await s.persistSession('s2');
      expect(await s.accessToken(), 's2');
    });
  });

  group('sesión que quedó de una instalación anterior', () {
    setUp(() => secure.values[_key] = 'de-antes');

    test('sin sesión propia de la app se descarta', () async {
      await storage().discardOrphan(isAppSignedIn: false);
      expect(secure.values, isEmpty);
    });

    test('con sesión propia se conserva', () async {
      await storage().discardOrphan(isAppSignedIn: true);
      expect(secure.values[_key], 'de-antes');
    });

    test('con una copia en claro por migrar no se toca nada', () async {
      previousVersionLeft('sesion-vieja');
      await storage().discardOrphan(isAppSignedIn: false);
      expect(secure.values[_key], 'de-antes');
      expect(await plain(), 'sesion-vieja');
    });
  });

  test('en iOS se puede leer con el teléfono bloqueado', () {
    expect(kAppSecureStorage.iOptions.params['accessibility'], 'first_unlock');
    expect(
      kAppSecureStorage.aOptions.params['encryptedSharedPreferences'],
      'true',
    );
    expect(kAppSecureStorage, isA<FlutterSecureStorage>());
  });
}
