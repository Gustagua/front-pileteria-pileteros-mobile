import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

void main() {
  late FakeConnectivity connectivity;
  late InMemorySyncTriggers triggers;
  late NetworkTriggerBridge bridge;

  setUp(() {
    connectivity = FakeConnectivity(NetworkKind.none);
    triggers = InMemorySyncTriggers();
    bridge = NetworkTriggerBridge(
      connectivity: connectivity,
      triggers: triggers,
    );
  });

  tearDown(() async {
    await bridge.dispose();
    connectivity.dispose();
    triggers.dispose();
  });

  test('arrancar no dispara nada, haya red o no', () async {
    await bridge.start();
    await pumpEventQueue();

    expect(triggers.fired, isEmpty);

    final withNetwork = NetworkTriggerBridge(
      connectivity: FakeConnectivity(NetworkKind.wifi),
      triggers: triggers,
    );
    await withNetwork.start();
    await pumpEventQueue();

    expect(triggers.fired, isEmpty);
    await withNetwork.dispose();
  });

  test('red recuperada: dispara networkRestored', () async {
    await bridge.start();

    connectivity.setKind(NetworkKind.wifi);
    await pumpEventQueue();

    expect(triggers.fired, [SyncTriggerReason.networkRestored]);
  });

  test('cambio de tipo con red (datos móviles a Wi-Fi): dispara', () async {
    connectivity.setKind(NetworkKind.mobile);
    await bridge.start();

    connectivity.setKind(NetworkKind.wifi);
    await pumpEventQueue();

    expect(triggers.fired, [SyncTriggerReason.networkRestored]);
  });

  test('perder la red no dispara', () async {
    connectivity.setKind(NetworkKind.wifi);
    await bridge.start();

    connectivity.setKind(NetworkKind.none);
    await pumpEventQueue();

    expect(triggers.fired, isEmpty);
  });

  test('un corte y vuelta dispara una vez por cada vuelta', () async {
    connectivity.setKind(NetworkKind.wifi);
    await bridge.start();

    connectivity
      ..setKind(NetworkKind.none)
      ..setKind(NetworkKind.mobile)
      ..setKind(NetworkKind.none)
      ..setKind(NetworkKind.wifi);
    await pumpEventQueue();

    expect(triggers.fired, [
      SyncTriggerReason.networkRestored,
      SyncTriggerReason.networkRestored,
    ]);
  });

  test(
    'después de dispose no dispara; start dos veces escucha una vez',
    () async {
      await bridge.start();
      await bridge.start();

      connectivity.setKind(NetworkKind.wifi);
      await pumpEventQueue();
      expect(triggers.fired, hasLength(1));

      await bridge.dispose();
      connectivity.setKind(NetworkKind.none);
      connectivity.setKind(NetworkKind.mobile);
      await pumpEventQueue();

      expect(triggers.fired, hasLength(1));
    },
  );
}
