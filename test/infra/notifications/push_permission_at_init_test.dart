// test/infra/notifications/push_permission_at_init_test.dart
//
// M-37a: el permiso de notificaciones se pide una sola vez, con explicación.
// En Android, el arranque de push no abre el diálogo del sistema.

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/notifications/push_notification_service.dart';

void main() {
  test(
    'Android: no pide el permiso al iniciar (lo pide la app con explicación)',
    () async {
      var calls = 0;
      final status = await requestPushPermissionAtInit(
        isAndroid: true,
        request: () async {
          calls++;
          return AuthorizationStatus.authorized;
        },
      );
      expect(status, isNull);
      expect(calls, 0);
    },
  );

  test('otras plataformas: lo pide y devuelve su estado', () async {
    var calls = 0;
    final status = await requestPushPermissionAtInit(
      isAndroid: false,
      request: () async {
        calls++;
        return AuthorizationStatus.denied;
      },
    );
    expect(status, AuthorizationStatus.denied);
    expect(calls, 1);
  });
}
