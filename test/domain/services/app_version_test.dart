// Comparador de versiones de la versión mínima obligatoria (SYNC-42).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/services/app_version.dart';

AppVersion v(String raw) => AppVersion.tryParse(raw)!;

void main() {
  group('AppVersion.tryParse', () {
    test('lee mayor.menor.parche', () {
      expect(v('2.1.5'), const AppVersion(2, 1, 5));
    });

    test('las partes que faltan valen 0', () {
      expect(v('2'), const AppVersion(2, 0, 0));
      expect(v('2.1'), const AppVersion(2, 1, 0));
    });

    test('ignora la compilación (+3) y una v inicial', () {
      expect(v('2.1.5+3'), const AppVersion(2, 1, 5));
      expect(v('v2.1.5'), const AppVersion(2, 1, 5));
    });

    test('ignora espacios alrededor', () {
      expect(v('  2.1.5 \n'), const AppVersion(2, 1, 5));
    });

    test('lee el prelanzamiento', () {
      expect(
        v('2.2.0-beta.1'),
        const AppVersion(2, 2, 0, preRelease: 'beta.1'),
      );
      expect(v('2.2.0-beta.1+7').preRelease, 'beta.1');
    });

    test('lo que no es una versión da null', () {
      for (final raw in <String?>[
        null,
        '',
        '   ',
        'abc',
        '1.2.3.4',
        '1..3',
        '-1.0.0',
        '1.0.x',
        'latest',
        '99999999999.0.0',
      ]) {
        expect(AppVersion.tryParse(raw), isNull, reason: 'entrada: $raw');
      }
    });
  });

  group('comparación', () {
    test('mayor, menor y parche se comparan como números, no como texto', () {
      expect(v('2.1.5').isOlderThan(v('2.1.6')), isTrue);
      expect(v('2.1.9').isOlderThan(v('2.1.10')), isTrue);
      expect(v('2.9.0').isOlderThan(v('2.10.0')), isTrue);
      expect(v('1.99.99').isOlderThan(v('2.0.0')), isTrue);
      expect(v('2.1.6').isOlderThan(v('2.1.5')), isFalse);
      expect(v('10.0.0').isOlderThan(v('9.9.9')), isFalse);
    });

    test('una versión igual no es menor', () {
      expect(v('2.1.5').isOlderThan(v('2.1.5')), isFalse);
      expect(v('2.1').isOlderThan(v('2.1.0')), isFalse);
      expect(v('2.1.5+3').isOlderThan(v('2.1.5+99')), isFalse);
      expect(v('2.1.5+99').isOlderThan(v('2.1.5+3')), isFalse);
    });

    test('un prelanzamiento es menor que la misma versión final', () {
      expect(v('2.2.0-beta.1').isOlderThan(v('2.2.0')), isTrue);
      expect(v('2.2.0').isOlderThan(v('2.2.0-beta.1')), isFalse);
      expect(v('2.1.9').isOlderThan(v('2.2.0-beta.1')), isTrue);
    });

    test('entre prelanzamientos: números como números, texto después', () {
      expect(v('1.0.0-alpha').isOlderThan(v('1.0.0-alpha.1')), isTrue);
      expect(v('1.0.0-alpha.1').isOlderThan(v('1.0.0-alpha.beta')), isTrue);
      expect(v('1.0.0-beta.2').isOlderThan(v('1.0.0-beta.11')), isTrue);
      expect(v('1.0.0-beta.11').isOlderThan(v('1.0.0-rc.1')), isTrue);
      expect(v('1.0.0-rc.1').isOlderThan(v('1.0.0-rc.1')), isFalse);
    });

    test('la lista queda ordenada con compareTo', () {
      final ordered = [
        '2.10.0',
        '2.2.0',
        '2.2.0-rc.1',
        '1.0.0',
        '2.9.9',
      ].map(v).toList()..sort();
      expect(ordered.map((e) => e.toString()), [
        '1.0.0',
        '2.2.0-rc.1',
        '2.2.0',
        '2.9.9',
        '2.10.0',
      ]);
    });
  });

  test('igualdad y toString', () {
    expect(v('2.1.5'), v('2.1.5+8'));
    expect(v('2.1.5').hashCode, v('2.1.5').hashCode);
    expect(v('2.1.5-rc.1').toString(), '2.1.5-rc.1');
  });
}
