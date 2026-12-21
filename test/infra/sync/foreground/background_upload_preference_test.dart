// test/infra/sync/foreground/background_upload_preference_test.dart
//
// La preferencia «segundo plano / sin segundo plano» persiste y el aviso del
// apagado automático se entrega una sola vez (mobile#70).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/background_upload_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const preference = SharedPrefsBackgroundUploadPreference();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('por defecto sube en segundo plano', () async {
    expect(await preference.isEnabled(), isTrue);
    expect(await preference.takePendingNotice(), isNull);
  });

  test('el piletero lo puede apagar y prender', () async {
    await preference.setEnabled(false);
    expect(await preference.isEnabled(), isFalse);
    await preference.setEnabled(true);
    expect(await preference.isEnabled(), isTrue);
  });

  test(
    'el apagado automático queda guardado y el aviso sale una vez',
    () async {
      await preference.disableAfterFailure(BackgroundUploadFailure.cutOff);

      expect(await preference.isEnabled(), isFalse);
      expect(
        await preference.takePendingNotice(),
        BackgroundUploadFailure.cutOff,
      );
      expect(await preference.takePendingNotice(), isNull);
      expect(await preference.isEnabled(), isFalse);
    },
  );

  test('volver a prenderlo borra un aviso que nadie vio', () async {
    await preference.disableAfterFailure(BackgroundUploadFailure.startRefused);
    await preference.setEnabled(true);

    expect(await preference.takePendingNotice(), isNull);
  });

  test('un valor guardado desconocido no rompe', () async {
    SharedPreferences.setMockInitialValues({
      SharedPrefsBackgroundUploadPreference.noticeKey: 'otra-cosa',
    });
    expect(await preference.takePendingNotice(), isNull);
  });
}
