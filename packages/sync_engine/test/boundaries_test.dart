import 'dart:io';

import 'package:test/test.dart';

/// El paquete es Dart puro: no importa Flutter ni nada de la app. Esa frontera
/// es la que permite mudarlo después a lib-core sin reescribir nada.
void main() {
  test('lib/ no importa Flutter, la app ni librerías de plataforma', () {
    final forbidden = RegExp(
      r'''^\s*(import|export)\s+['"](package:(flutter|gpg|gustagua_core|gustagua_ui|hive|hive_flutter|hive_ce|hive_ce_flutter|supabase|supabase_flutter|workmanager|connectivity_plus|shared_preferences|flutter_secure_storage)\b[^'"]*|dart:(ui|html|js|js_interop))['"]''',
      multiLine: true,
    );
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final text = entity.readAsStringSync();
      for (final match in forbidden.allMatches(text)) {
        offenders.add('${entity.path}: ${match.group(0)!.trim()}');
      }
    }

    expect(offenders, isEmpty);
  });

  test('el pubspec no depende de Flutter ni de la app', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    expect(pubspec, isNot(contains('sdk: flutter')));
    expect(pubspec, isNot(contains('gustagua_core')));
    expect(pubspec, isNot(contains('path: ../..')));
  });

  test('declara la misma versión de Dart que el mobile', () {
    final own = RegExp(r'sdk:\s*"([^"]+)"')
        .firstMatch(File('pubspec.yaml').readAsStringSync())!
        .group(1);

    expect(own, '>=3.9.0 <4.0.0');
  });
}
