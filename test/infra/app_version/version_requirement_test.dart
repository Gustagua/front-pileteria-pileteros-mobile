// Lectura de la fila de public.app_versions (SYNC-42).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/app_version/version_requirement.dart';

void main() {
  test('sin fila no hay requisito', () {
    expect(VersionRequirement.fromRow(null), isNull);
  });

  test('toma min_version y un update_url https', () {
    final r = VersionRequirement.fromRow({
      'min_version': '2.2.0',
      'update_url': 'https://play.google.com/store/apps/details?id=x.y',
    })!;
    expect(r.minVersion, '2.2.0');
    expect(
      r.updateUrl,
      Uri.parse('https://play.google.com/store/apps/details?id=x.y'),
    );
  });

  test('update_url ausente o vacío = sin enlace', () {
    expect(
      VersionRequirement.fromRow({'min_version': '2.2.0'})!.updateUrl,
      isNull,
    );
    expect(
      VersionRequirement.fromRow({
        'min_version': '2.2.0',
        'update_url': null,
      })!.updateUrl,
      isNull,
    );
    expect(
      VersionRequirement.fromRow({
        'min_version': '2.2.0',
        'update_url': '  ',
      })!.updateUrl,
      isNull,
    );
  });

  test('un update_url que no es https con host no se acepta', () {
    for (final url in [
      'http://example.com/app',
      'intent://scan/#Intent;scheme=zxing;end',
      'javascript:alert(1)',
      'tel:+5491100000000',
      'https://',
      'no es un enlace',
    ]) {
      final r = VersionRequirement.fromRow({
        'min_version': '2.2.0',
        'update_url': url,
      })!;
      expect(r.updateUrl, isNull, reason: url);
    }
  });

  test('una min_version ilegible o de otro tipo no genera requisito', () {
    expect(VersionRequirement.fromRow({'min_version': 'pronto'}), isNull);
    expect(VersionRequirement.fromRow({'min_version': ''}), isNull);
    expect(VersionRequirement.fromRow({'min_version': 2}), isNull);
    expect(VersionRequirement.fromRow({}), isNull);
  });
}
