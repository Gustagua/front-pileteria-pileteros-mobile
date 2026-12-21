// QA #8 (G-20): guardas de regresión del análisis estático estricto.
// Si alguien baja una regla a info, quita `test/` del análisis o vuelve a
// `--no-fatal-warnings`, el check ya no corta con warnings nuevos.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String options;
  late String check;

  setUpAll(() {
    options = File('analysis_options.yaml').readAsStringSync();
    check = File('bin/check.sh').readAsStringSync();
  });

  const reglas = [
    'avoid_print',
    'unawaited_futures',
    'prefer_const_constructors',
    'always_declare_return_types',
    'use_build_context_synchronously',
  ];

  for (final regla in reglas) {
    test('la regla $regla está activa y promovida a warning', () {
      expect(
        RegExp('^\\s+$regla: warning\\s*\$', multiLine: true).hasMatch(options),
        isTrue,
        reason: '$regla debe estar en analyzer.errors como warning',
      );
      expect(
        RegExp('^\\s+$regla: true\\s*\$', multiLine: true).hasMatch(options),
        isTrue,
        reason: '$regla debe estar en linter.rules',
      );
    });
  }

  test('el check analiza lib y test y los warnings son fatales', () {
    final lineas = check
        .split('\n')
        .where((l) => l.trimLeft().startsWith('flutter analyze'))
        .toList();
    expect(lineas, hasLength(1));
    expect(lineas.single, contains('lib test'));
    expect(lineas.single, isNot(contains('--no-fatal-warnings')));
    expect(lineas.single, contains('--no-fatal-infos'));
  });

  test(
    'test/integration es lo único de test/ que queda fuera del análisis',
    () {
      expect(options, contains('"test/integration/**"'));
      expect(options, isNot(contains('"test/**"')));
      expect(options, isNot(contains('"lib/**"')));
    },
  );

  test('el baseline documentado existe y lista cada info que queda', () {
    final doc = File('docs/lint-baseline.md').readAsStringSync();
    expect(doc, contains('initialValue'));
    expect(doc, contains('publishableKey'));
    expect(doc, contains('use_super_parameters'));
  });
}
