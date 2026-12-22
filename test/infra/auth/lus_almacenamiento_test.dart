// test/infra/auth/lus_almacenamiento_test.dart
//
// mobile#139: los datos del desbloqueo sin conexión usan la misma configuración
// del almacenamiento seguro que la sesión.

import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/auth/lus_key_service.dart';
import 'package:gpg/infra/auth/secure_session_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_secure_storage.dart';

const _password = 'clave-del-piletero';

/// Las opciones con las que las versiones anteriores abrían el LUS.
const _anterior = FlutterSecureStorage();

/// El LUS como lo arma la app: con la configuración que usa de verdad.
LusKeyService _app(DeviceSecureStorage device) =>
    LusKeyService.withStorage(device.open(LusKeyService().storage));

SecureSessionStorage _session(DeviceSecureStorage device) =>
    SecureSessionStorage(
      persistSessionKey: 'sb-test-auth-token',
      secureStorage: device.open(kAppSecureStorage),
    );

/// Lo que dejaba escrito una versión anterior.
Future<void> _provisionAnterior(DeviceSecureStorage device) =>
    LusKeyService.withStorage(device.open(_anterior)).provision(_password);

Future<void> _usarSesion(DeviceSecureStorage device) async {
  final session = _session(device);
  await session.persistSession('{"access_token":"a"}');
  expect(await session.accessToken(), '{"access_token":"a"}');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('el LUS y la sesión comparten la configuración', () {
    expect(LusKeyService().storage, same(kAppSecureStorage));
  });

  test('en lib/ no hay otra instancia del almacenamiento seguro', () {
    final constructions = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final _ in RegExp(
            r'\bFlutterSecureStorage\s*\(',
          ).allMatches(file.readAsStringSync()))
            file.path,
    ];
    expect(constructions, ['lib/infra/auth/secure_session_storage.dart']);
  });

  group('Android', () {
    test('el desbloqueo anda después de leer y escribir la sesión', () async {
      final device = DeviceSecureStorage.android();
      final lus = _app(device);
      await lus.provision(_password);

      await _usarSesion(device);

      expect(await lus.isProvisioned(), isTrue);
      expect(await lus.verify(_password), isTrue);
      expect((await lus.readDerivationParams()).verifier, isNotEmpty);
    });

    test('actualizar: se encuentran los datos ya movidos', () async {
      final device = DeviceSecureStorage.android();
      await _provisionAnterior(device);
      await _usarSesion(device);
      expect(device.plain, isEmpty);

      expect(await _app(device).verify(_password), isTrue);
    });

    test('actualizar: se encuentran los datos sin mover', () async {
      final device = DeviceSecureStorage.android();
      await _provisionAnterior(device);
      expect(device.plain, isNotEmpty);

      expect(await _app(device).verify(_password), isTrue);
    });

    test('cerrar sesión borra los datos movidos', () async {
      final device = DeviceSecureStorage.android();
      await _provisionAnterior(device);
      await _usarSesion(device);

      await _app(device).clear();

      expect(await _app(device).isProvisioned(), isFalse);
      expect(device.keys.where((k) => k.startsWith('lus_')), isEmpty);
    });
  });

  group('iOS', () {
    test('lee lo guardado con la accesibilidad anterior', () async {
      final device = DeviceSecureStorage.ios();
      await _provisionAnterior(device);
      expect(device.keychain.values.map((e) => e.accessibility).toSet(), {
        'unlocked',
      });

      await _usarSesion(device);

      final lus = _app(device);
      expect(await lus.isProvisioned(), isTrue);
      expect(await lus.verify(_password), isTrue);
    });

    test(
      'cerrar sesión borra también lo de la accesibilidad anterior',
      () async {
        final device = DeviceSecureStorage.ios();
        await _provisionAnterior(device);

        await _app(device).clear();

        expect(device.keys, isEmpty);
      },
    );
  });

  for (final (name, create) in [
    ('Android', DeviceSecureStorage.android),
    ('iOS', DeviceSecureStorage.ios),
  ]) {
    test('$name: reemplazar deja solo la contraseña nueva', () async {
      final device = create();
      await _provisionAnterior(device);

      final lus = _app(device);
      await lus.replace('clave-nueva');

      expect(await lus.verify('clave-nueva'), isTrue);
      expect(await lus.verify(_password), isFalse);
    });
  }

  test('una escritura que falla a mitad no deja datos a medias', () async {
    final device = DeviceSecureStorage.android();
    await _app(device).provision(_password);
    device.failingWrites.add('lus_verifier_v1');

    await expectLater(_app(device).replace('clave-nueva'), throwsStateError);

    expect(await _app(device).isProvisioned(), isFalse);
  });
}
