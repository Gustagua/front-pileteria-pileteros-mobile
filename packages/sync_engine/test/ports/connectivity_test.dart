import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

void main() {
  late FakeConnectivity connectivity;

  setUp(() => connectivity = FakeConnectivity(NetworkKind.none));
  tearDown(() => connectivity.dispose());

  group('contrato de la conectividad', () {
    test('check devuelve la red de ahora', () async {
      expect(await connectivity.check(), NetworkKind.none);

      connectivity.setKind(NetworkKind.mobile);

      expect(await connectivity.check(), NetworkKind.mobile);
    });

    test(
      'avisa cada cambio de tipo, en orden, y no repite el actual',
      () async {
        final seen = <NetworkKind>[];
        final sub = connectivity.changes.listen(seen.add);

        connectivity
          ..setKind(NetworkKind.none)
          ..setKind(NetworkKind.mobile)
          ..setKind(NetworkKind.mobile)
          ..setKind(NetworkKind.wifi)
          ..setKind(NetworkKind.none);
        await pumpEventQueue();

        expect(seen, [NetworkKind.mobile, NetworkKind.wifi, NetworkKind.none]);
        await sub.cancel();
      },
    );

    test('solo «none» es no tener red', () {
      expect(NetworkKind.none.isOnline, isFalse);
      for (final kind in [
        NetworkKind.wifi,
        NetworkKind.mobile,
        NetworkKind.other,
      ]) {
        expect(kind.isOnline, isTrue, reason: kind.name);
      }
    });
  });
}
