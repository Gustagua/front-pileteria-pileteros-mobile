// Guarda por texto fuente del cableado de la versión mínima (SYNC-42):
// main.dart y service_locator.dart arrastran workmanager y no compilan en
// test, así que se comprueba que sigan conectados.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final main = File('lib/main.dart').readAsStringSync();
  final locator = File('lib/core/service_locator.dart').readAsStringSync();

  test('la guarda envuelve toda la app en el builder de MaterialApp', () {
    expect(main, contains('builder: (context, child) => AppUpdateGuard('));
    expect(main, contains('ServiceLocator.instance.appVersionGate'));
  });

  test('se consulta al abrir con sesión, al iniciar sesión y al volver', () {
    expect(
      RegExp(
        r'if \(isAuthenticated\) \{\s*_checkMinimumVersion\(\);',
      ).hasMatch(main),
      isTrue,
      reason: 'al abrir la app con sesión iniciada',
    );
    expect(
      RegExp(
        r'_isAuthenticated = true\);\s*_checkMinimumVersion\(\);',
      ).hasMatch(main),
      isTrue,
      reason: 'al iniciar sesión',
    );
    expect(main, contains('_checkMinimumVersion(onlyIfStale: true);'));
  });

  test('lee la fila de esta app (gpg) según la plataforma', () {
    expect(locator, contains("appCode: 'gpg'"));
    expect(locator, contains("Platform.isIOS ? 'ios' : 'android'"));
  });
}
