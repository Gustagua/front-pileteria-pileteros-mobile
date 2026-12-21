// test/presentation/features/sync/sync_keep_screen_on_test.dart
//
// M-38b: la pantalla «Sincronización» mantiene la pantalla encendida mientras
// está abierta y deja de pedirlo al salir de ella (volver y reentrar incluido).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/screen/screen_awake.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import 'fake_sync_engine.dart';

class _FakeGateway implements ScreenAwakeGateway {
  final List<bool> calls = [];
  @override
  Future<void> setKeepOn(bool keepOn) async => calls.add(keepOn);
}

void main() {
  late SyncRig rig;
  late SyncStatusController controller;
  late _FakeGateway gateway;
  late ScreenAwake awake;

  setUp(() {
    rig = SyncRig();
    controller = rig.controller();
    gateway = _FakeGateway();
  });

  tearDown(() {
    ScreenAwake.useForTesting(null);
    controller.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    // Se arma dentro del test: sus futuros tienen que vivir en la zona del test.
    awake = ScreenAwake(gateway: gateway);
    ScreenAwake.useForTesting(awake);
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: GustaguaTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => SyncView.open(context, controller),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('abrir la pantalla enciende y salir apaga', (tester) async {
    await pumpApp(tester);
    expect(gateway.calls, isEmpty);

    await tester.tap(find.text('abrir'));
    await settle(tester);
    expect(find.text('Sincronización'), findsOneWidget);
    expect(awake.isRequested, isTrue);
    expect(gateway.calls, [true]);

    Navigator.of(tester.element(find.text('Sincronización'))).pop();
    await settle(tester);
    expect(awake.isRequested, isFalse);
    expect(gateway.calls, [true, false]);
  });

  testWidgets('volver y reentrar enciende de nuevo, sin dejar pedidos '
      'colgados', (tester) async {
    await pumpApp(tester);

    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('abrir'));
      await settle(tester);
      expect(awake.isRequested, isTrue);
      Navigator.of(tester.element(find.text('Sincronización'))).pop();
      await settle(tester);
      expect(awake.isRequested, isFalse);
    }

    expect(gateway.calls, [true, false, true, false]);
  });
}
