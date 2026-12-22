// test/presentation/features/settings/background_upload_cableado_test.dart
//
// mobile#90: guardas por texto fuente del cableado que no se puede armar en un
// test (service_locator, settings_view y home_view arrastran toda la app): el
// ajuste solo en Android, el puente y el ajuste comparten UNA preferencia y el
// apagado automático llega a Home y al ajuste.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  final locator = _read('lib/core/service_locator.dart');
  final settings = _read('lib/presentation/features/settings/views/settings_view.dart');
  final home = _read('lib/presentation/features/home/views/home_view.dart');

  test('el puente del motor y el ajuste usan la misma preferencia', () {
    expect(
      locator,
      contains('preference: _backgroundUploadPreference,'),
      reason: 'el puente lee la preferencia que cambia el ajuste',
    );
    expect(
      locator,
      isNot(contains('preference: const SharedPrefsBackgroundUploadPreference()')),
    );
    expect(settings, contains('preference: sl.backgroundUploadPreference'));
  });

  test('el ajuste se ve solo en Android', () {
    final i = settings.indexOf('BackgroundUploadTile(');
    expect(i, greaterThan(0));
    final before = settings.substring(0, i);
    expect(
      before.split('PhotoWifiOnlyTile(').last,
      contains('defaultTargetPlatform == TargetPlatform.android'),
    );
  });

  test('el apagado automático llega a Home y al ajuste', () {
    expect(locator, contains('bridge.fallbacks.listen('));
    expect(locator, contains('_backgroundUploadFallbacks.add(reason)'));
    expect(settings, contains('fallbacks: sl.backgroundUploadFallbacks'));
    expect(home, contains('sl.backgroundUploadFallbacks.listen('));
    // También un apagado que pasó con la app cerrada.
    expect(home, contains('showPendingBackgroundUploadNotice('));
    expect(home, contains('await _noticeBackgroundUploadOff();'));
  });
}
