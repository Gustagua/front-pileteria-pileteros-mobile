// test/infra/sync/photo_policy/cableado_test.dart
//
// El cableado de «Subir fotos solo con Wi-Fi» (mobile#40) por texto fuente:
// `service_locator.dart` y la vista de Configuración arrastran plugins que no
// compilan en test, así que no se pueden armar acá.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final locator = File('lib/core/service_locator.dart').readAsStringSync();
  final settings = File(
    'lib/presentation/features/settings/views/settings_view.dart',
  ).readAsStringSync();

  test('el motor recibe la política de fotos con la preferencia y la red', () {
    expect(locator, contains('photoPolicy: WifiOnlyPhotoPolicy('));
    expect(locator, contains('preference: _photoUploadPreference'));
    expect(locator, contains('connectivity: connectivity'));
  });

  test('cambiar el ajuste avisa al motor', () {
    expect(locator, contains('void notifyPhotoPreferenceChanged() =>'));
    expect(locator, contains('_syncRuntime?.preferenceChanged()'));
    expect(settings, contains('onChanged: sl.notifyPhotoPreferenceChanged'));
  });

  test(
    'el ajuste está en Configuración, dentro de la sección Sincronización',
    () {
      expect(settings, contains('PhotoWifiOnlyTile('));
      expect(settings, contains('preference: sl.photoUploadPreference'));
      expect(settings, contains('progress: sl.syncProgress'));
      expect(
        settings.indexOf('_buildSyncSection(\n    BuildContext'),
        lessThan(settings.indexOf('PhotoWifiOnlyTile(')),
      );
    },
  );

  test('la preferencia es del teléfono: una sola clave, sin usuario', () {
    final pref = File(
      'lib/infra/sync/photo_policy/photo_upload_preference.dart',
    ).readAsStringSync();
    expect(pref, contains("'sync_photos_wifi_only'"));
  });
}
