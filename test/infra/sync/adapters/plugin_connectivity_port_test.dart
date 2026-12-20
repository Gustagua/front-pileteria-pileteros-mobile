// test/infra/sync/adapters/plugin_connectivity_port_test.dart
//
// SYNC-22 (mobile#64): el adaptador de conectividad del motor. Hay red o no,
// de qué tipo, red recuperada y cambio de tipo (lo usa mobile#40).

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/plugin_connectivity_port.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

void main() {
  late StreamController<List<ConnectivityResult>> plugin;
  late List<ConnectivityResult> now;
  late PluginConnectivityPort port;

  setUp(() {
    plugin = StreamController<List<ConnectivityResult>>.broadcast();
    now = [ConnectivityResult.none];
    port = PluginConnectivityPort(
      read: () async => now,
      onChanged: plugin.stream,
    );
  });

  tearDown(() async {
    await port.dispose();
    await plugin.close();
  });

  group('qué tipo de red hay', () {
    test('lo que dicen el plugin y su lista', () {
      NetworkKind kind(List<ConnectivityResult> r) =>
          PluginConnectivityPort.kindOf(r);

      expect(kind(const []), NetworkKind.none);
      expect(kind([ConnectivityResult.none]), NetworkKind.none);
      expect(kind([ConnectivityResult.wifi]), NetworkKind.wifi);
      expect(kind([ConnectivityResult.mobile]), NetworkKind.mobile);
      expect(kind([ConnectivityResult.ethernet]), NetworkKind.other);
      expect(kind([ConnectivityResult.bluetooth]), NetworkKind.other);
      expect(kind([ConnectivityResult.other]), NetworkKind.other);
    });

    test('con varias redes gana la que el sistema usa de preferencia', () {
      NetworkKind kind(List<ConnectivityResult> r) =>
          PluginConnectivityPort.kindOf(r);

      expect(
        kind([ConnectivityResult.mobile, ConnectivityResult.wifi]),
        NetworkKind.wifi,
      );
      expect(
        kind([ConnectivityResult.mobile, ConnectivityResult.ethernet]),
        NetworkKind.other,
      );
      expect(
        kind([ConnectivityResult.none, ConnectivityResult.mobile]),
        NetworkKind.mobile,
      );
    });

    test('una VPN no es una red: sobre datos móviles son datos móviles', () {
      expect(
        PluginConnectivityPort.kindOf([
          ConnectivityResult.vpn,
          ConnectivityResult.mobile,
        ]),
        NetworkKind.mobile,
      );
      expect(
        PluginConnectivityPort.kindOf([ConnectivityResult.vpn]),
        NetworkKind.other,
      );
    });

    test('check lee la red de ahora', () async {
      expect(await port.check(), NetworkKind.none);

      now = [ConnectivityResult.mobile];

      expect(await port.check(), NetworkKind.mobile);
    });
  });

  group('cambios', () {
    test('la primera lectura no es un cambio', () async {
      final seen = <NetworkKind>[];
      final sub = port.changes.listen(seen.add);

      now = [ConnectivityResult.wifi];
      await port.check();
      await pumpEventQueue();

      expect(seen, isEmpty);
      await sub.cancel();
    });

    test('sin red, red recuperada, cambio de tipo y corte, en orden', () async {
      await port.check();
      final seen = <NetworkKind>[];
      final sub = port.changes.listen(seen.add);

      plugin
        ..add([ConnectivityResult.mobile])
        ..add([ConnectivityResult.mobile, ConnectivityResult.vpn])
        ..add([ConnectivityResult.wifi])
        ..add([ConnectivityResult.none]);
      await pumpEventQueue();

      expect(seen, [NetworkKind.mobile, NetworkKind.wifi, NetworkKind.none]);
      await sub.cancel();
    });

    test(
      'una lectura que cambió lo último que se supo también avisa',
      () async {
        now = [ConnectivityResult.wifi];
        await port.check();
        final seen = <NetworkKind>[];
        final sub = port.changes.listen(seen.add);

        now = [ConnectivityResult.mobile];
        await port.check();
        await pumpEventQueue();

        expect(seen, [NetworkKind.mobile]);
        await sub.cancel();
      },
    );

    test('una lectura lenta no pisa un aviso más nuevo', () async {
      final slow = Completer<List<ConnectivityResult>>();
      port = PluginConnectivityPort(
        read: () => slow.future,
        onChanged: plugin.stream,
      );
      final seen = <NetworkKind>[];
      final sub = port.changes.listen(seen.add);

      final reading = port.check();
      plugin.add([ConnectivityResult.wifi]);
      await pumpEventQueue();
      slow.complete([ConnectivityResult.none]);

      expect(await reading, NetworkKind.wifi);
      await pumpEventQueue();
      expect(seen, isEmpty);
      await sub.cancel();
    });

    test('un error del plugin no cambia lo que se sabe', () async {
      now = [ConnectivityResult.wifi];
      await port.check();
      final seen = <NetworkKind>[];
      final sub = port.changes.listen(seen.add);

      plugin.addError(StateError('falla del plugin'));
      await pumpEventQueue();

      expect(seen, isEmpty);
      await sub.cancel();
    });
  });

  test(
    'con el puente de disparadores: red recuperada y cambio de tipo',
    () async {
      final triggers = InMemorySyncTriggers();
      final bridge = NetworkTriggerBridge(
        connectivity: port,
        triggers: triggers,
      );
      await bridge.start();

      plugin.add([ConnectivityResult.mobile]);
      plugin.add([ConnectivityResult.wifi]);
      plugin.add([ConnectivityResult.none]);
      await pumpEventQueue();

      expect(triggers.fired, [
        SyncTriggerReason.networkRestored,
        SyncTriggerReason.networkRestored,
      ]);
      await bridge.dispose();
      triggers.dispose();
    },
  );
}
