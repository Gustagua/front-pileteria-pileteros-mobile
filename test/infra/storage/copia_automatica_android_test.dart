// test/infra/storage/copia_automatica_android_test.dart
//
// mobile#134: la sesión queda afuera de la copia automática de Android; todo lo
// demás se sigue copiando.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const res = 'android/app/src/main/res/xml';
  const sessionFiles = [
    'FlutterSharedPreferences.xml',
    'FlutterSecureStorage.xml',
    'FlutterSecureKeyStorage.xml',
  ];

  List<String> excluded(String xml) => [
    for (final m in RegExp(
      r'<exclude domain="sharedpref" path="([^"]+)"',
    ).allMatches(xml))
      m.group(1)!,
  ];

  test('el manifiesto apunta a las dos reglas', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android:fullBackupContent="@xml/backup_rules"'));
    expect(
      manifest,
      contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
    );
  });

  test('hasta Android 11 excluye la sesión y nada más', () {
    final xml = File('$res/backup_rules.xml').readAsStringSync();
    expect(excluded(xml), sessionFiles);
    expect('<exclude'.allMatches(xml), hasLength(sessionFiles.length));
    expect(xml, isNot(contains('<include')));
  });

  test('desde Android 12 excluye lo mismo en la copia y en el pase', () {
    final xml = File('$res/data_extraction_rules.xml').readAsStringSync();
    for (final section in ['cloud-backup', 'device-transfer']) {
      final body = xml.split('<$section>')[1].split('</$section>').first;
      expect(excluded(body), sessionFiles, reason: section);
    }
    expect(xml, isNot(contains('<include')));
  });
}
