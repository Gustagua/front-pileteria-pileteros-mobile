// test/presentation/features/sync/sync_status_hub_test.dart
//
// Un controlador del estado de la cola por usuario de la sesión (mobile#73).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';

import 'fake_sync_engine.dart';

void main() {
  late String? user;
  late Map<String, SyncRig> rigs;
  late int created;
  late SyncStatusHub hub;
  var motorListo = true;

  setUp(() {
    user = 'u1';
    rigs = {};
    created = 0;
    motorListo = true;
    hub = SyncStatusHub(
      currentUserId: () => user,
      create: (owner) {
        if (!motorListo) return null;
        created++;
        final rig = rigs.putIfAbsent(owner, () => SyncRig(ownerId: owner));
        return rig.controller();
      },
    );
  });
  tearDown(() => hub.release());

  test('sin sesión no hay estado', () {
    user = null;
    expect(hub.controller, isNull);
    user = '';
    expect(hub.controller, isNull);
    expect(created, 0);
  });

  test('con sesión arma uno solo y lo reparte', () {
    final first = hub.controller;
    final second = hub.controller;

    expect(first, isNotNull);
    expect(identical(first, second), isTrue);
    expect(created, 1);
  });

  test('con el motor sin arrancar devuelve nulo y lo intenta de nuevo', () {
    motorListo = false;
    expect(hub.controller, isNull);

    motorListo = true;
    expect(hub.controller, isNotNull);
    expect(created, 1);
  });

  test('si cambia el usuario, cierra el anterior y arma otro', () async {
    final first = hub.controller!;
    await first.start();

    user = 'u2';
    final second = hub.controller!;

    expect(identical(first, second), isFalse);
    expect(created, 2);
    // El anterior quedó cerrado: sigue siendo seguro pedirle que se vuelva a
    // leer, y no avisa a nadie.
    var notified = 0;
    expect(() => first.addListener(() => notified++), throwsFlutterError);
    expect(notified, 0);
  });

  test('release deja el hub listo para armar otro', () {
    final first = hub.controller;
    hub.release();

    final second = hub.controller;

    expect(identical(first, second), isFalse);
    expect(created, 2);
  });
}
