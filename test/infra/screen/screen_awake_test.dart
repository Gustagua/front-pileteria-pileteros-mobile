// test/infra/screen/screen_awake_test.dart
//
// M-38b: la pantalla encendida de «Sincronización». La cuenta de pedidos, el
// canal nativo (mismo nombre en Kotlin y Swift) y los casos límite: pedir y
// soltar seguido, soltar dos veces, dos pantallas a la vez y una plataforma
// que falla.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/screen/screen_awake.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;

class _FakeGateway implements ScreenAwakeGateway {
  final List<bool> calls = [];
  Object? error;
  Completer<void>? gate;

  @override
  Future<void> setKeepOn(bool keepOn) async {
    calls.add(keepOn);
    if (gate != null) await gate!.future;
    if (error != null) throw error!;
  }
}

class _Logger extends NullLogger {
  _Logger();
  final List<String> warnings = [];
  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      warnings.add('${ctx?['event']}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeGateway gateway;
  late _Logger logger;
  late ScreenAwake awake;

  setUp(() {
    gateway = _FakeGateway();
    logger = _Logger();
    awake = ScreenAwake(gateway: gateway, logger: logger);
  });

  test('el primer pedido enciende y soltarlo apaga', () async {
    final lease = awake.acquire();
    await awake.settled;
    expect(gateway.calls, [true]);
    expect(awake.isRequested, isTrue);

    lease.release();
    await awake.settled;
    expect(gateway.calls, [true, false]);
    expect(awake.isRequested, isFalse);
  });

  test('soltar dos veces el mismo pedido es lo mismo que soltarlo una', () async {
    final first = awake.acquire();
    final second = awake.acquire();
    await awake.settled;

    first
      ..release()
      ..release();
    await awake.settled;

    expect(awake.isRequested, isTrue, reason: 'el otro pedido sigue');
    expect(gateway.calls, [true]);

    second.release();
    await awake.settled;
    expect(gateway.calls, [true, false]);
  });

  test('dos pantallas a la vez: la que se va no apaga la de la otra', () async {
    final a = awake.acquire();
    final b = awake.acquire();
    a.release();
    await awake.settled;
    expect(gateway.calls, [true]);

    b.release();
    await awake.settled;
    expect(gateway.calls, [true, false]);
  });

  test('pedir y soltar seguido, sin esperar, termina apagada y en orden',
      () async {
    gateway.gate = Completer<void>();
    awake.acquire().release();
    awake.acquire().release();
    gateway.gate!.complete();
    await awake.settled;

    expect(awake.isRequested, isFalse);
    expect(gateway.calls.isEmpty || gateway.calls.last == false, isTrue);
  });

  test('si la plataforma falla no lanza, lo deja en el log y reintenta con el '
      'próximo cambio', () async {
    gateway.error = PlatformException(code: 'x');
    final lease = awake.acquire();
    await awake.settled;
    expect(logger.warnings, ['screen_awake_failed']);

    gateway.error = null;
    lease.release();
    awake.acquire();
    await awake.settled;
    expect(gateway.calls.last, true);
  });

  group('canal nativo', () {
    const channel = MethodChannel('com.gustagua.gpg/keep_screen_on');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<String> methods;

    setUp(() {
      methods = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        return null;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('el nombre del canal es el mismo que en Kotlin y Swift', () {
      expect(
        MethodChannelScreenAwakeGateway.channelName,
        'com.gustagua.gpg/keep_screen_on',
      );
    });

    test('enable y disable', () async {
      const gateway = MethodChannelScreenAwakeGateway();
      await gateway.setKeepOn(true);
      await gateway.setKeepOn(false);
      expect(methods, ['enable', 'disable']);
    });
  });
}
