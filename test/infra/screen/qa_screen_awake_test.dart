// test/infra/screen/qa_screen_awake_test.dart
//
// QA de #76 (M-38b): la pantalla encendida de «Sincronización» cuando la
// plataforma falla al APAGAR (el caso de fallar al encender ya lo cubre
// `screen_awake_test.dart`), y la salida de la pantalla con el pedido todavía
// en vuelo.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/screen/screen_awake.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;

class _Gateway implements ScreenAwakeGateway {
  final List<bool> calls = [];
  bool isOn = false;
  Object? failNext;

  @override
  Future<void> setKeepOn(bool keepOn) async {
    calls.add(keepOn);
    final error = failNext;
    if (error != null) {
      failNext = null;
      throw error;
    }
    isOn = keepOn;
  }
}

void main() {
  late _Gateway gateway;
  late ScreenAwake awake;

  setUp(() {
    gateway = _Gateway();
    awake = ScreenAwake(gateway: gateway, logger: const NullLogger());
  });

  test(
    'si la plataforma falla al apagar, la pantalla no queda encendida para '
    'siempre: se reintenta sin esperar a que alguien vuelva a abrir la pantalla',
    () async {
      final lease = awake.acquire();
      await awake.settled;
      expect(gateway.isOn, isTrue);

      gateway.failNext = PlatformException(code: 'x');
      lease.release();
      await awake.settled;
      // Pasa un rato sin que nadie abra ni cierre «Sincronización».
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await awake.settled;

      expect(awake.isRequested, isFalse);
      expect(
        gateway.isOn,
        isFalse,
        reason: 'nadie pide la pantalla encendida y sigue encendida',
      );
    },
    skip:
        'QA #76: si el apagado falla una vez, ScreenAwake no lo reintenta y la '
        'pantalla (FLAG_KEEP_SCREEN_ON / isIdleTimerDisabled) queda encendida '
        'en toda la app hasta la próxima vez que se abra y cierre '
        '«Sincronización»',
  );

  test(
    'si falla al apagar, el próximo pedido y soltado la deja apagada',
    () async {
      final lease = awake.acquire();
      await awake.settled;
      gateway.failNext = PlatformException(code: 'x');
      lease.release();
      await awake.settled;

      awake.acquire().release();
      await awake.settled;

      expect(gateway.isOn, isFalse);
    },
  );

  test(
    'soltar el pedido con el encendido todavía en vuelo termina apagada',
    () async {
      final lease = awake.acquire();
      lease.release();
      await awake.settled;

      expect(gateway.isOn, isFalse);
      expect(awake.isRequested, isFalse);
    },
  );
}
