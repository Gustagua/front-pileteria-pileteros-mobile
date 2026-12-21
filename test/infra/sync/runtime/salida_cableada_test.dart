// test/infra/sync/runtime/salida_cableada_test.dart
//
// M-38b: guardas por texto fuente de lo que no se puede ejecutar en Linux (el
// código nativo de Kotlin y Swift) y del cableado en el ServiceLocator, que no
// se arma en tests. Si alguien cambia un nombre de canal de un solo lado, falla
// acá y no en un teléfono.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/screen/screen_awake.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  test('el canal de pantalla encendida es el mismo en Dart, Kotlin y Swift', () {
    const name = MethodChannelScreenAwakeGateway.channelName;
    final kotlin = _read(
      'android/app/src/main/kotlin/com/gustagua/gpg/MainActivity.kt',
    );
    final swift = _read('ios/Runner/AppDelegate.swift');

    expect(kotlin, contains('"$name"'));
    expect(swift, contains('"$name"'));
    for (final method in ['enable', 'disable']) {
      expect(kotlin, contains('"$method"'));
      expect(swift, contains('"$method"'));
    }
    expect(kotlin, contains('FLAG_KEEP_SCREEN_ON'));
    expect(swift, contains('isIdleTimerDisabled'));
  });

  test('la pantalla «Sincronización» pide la pantalla encendida', () {
    final view = _read('lib/presentation/features/sync/views/sync_view.dart');
    expect(view, contains('KeepScreenOn('));
  });

  test('solo iOS arma la prórroga y se la pasa al motor', () {
    final locator = _read('lib/core/service_locator.dart');
    expect(locator, contains('backgroundGrace: Platform.isIOS'));
    expect(locator, contains('AppBackgroundGrace.instance'));
  });

  test('al salir, la app pasa por appPaused() y al volver por appResumed()',
      () {
    final main = _read('lib/main.dart');
    expect(main, contains('runtime.appPaused()'));
    expect(main, contains('runtime.appResumed()'));
  });
}
