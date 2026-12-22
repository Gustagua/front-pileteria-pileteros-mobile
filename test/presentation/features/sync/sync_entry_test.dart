// test/presentation/features/sync/sync_entry_test.dart
//
// La entrada a «Sincronización» en Configuración → «Cola de Envío» (mobile#73).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:sync_engine/sync_engine.dart';

import 'fake_sync_engine.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    SyncStatusController? controller,
    VoidCallback onOpen, {
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(360, 800),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: SyncEntry(controller: controller, onOpen: onOpen),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('con estado muestra el indicador real y abre al tocarlo', (
    tester,
  ) async {
    final rig = SyncRig();
    final controller = rig.controller();
    addTearDown(controller.dispose);
    await tester.runAsync(() async {
      await rig.enqueueReport('r1', photos: 1);
      await rig.markDone(['r1']);
      await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
      await controller.start();
    });
    var opened = 0;

    await pump(tester, controller, () => opened++);

    expect(find.text('Necesita atención'), findsOneWidget);
    await tester.tap(find.byType(SyncIndicatorBar));
    expect(opened, 1);
  });

  testWidgets('un producto rechazado también se ve y se llega a su pantalla', (
    tester,
  ) async {
    final rig = SyncRig();
    final controller = rig.controller();
    addTearDown(controller.dispose);
    await tester.runAsync(() async {
      await rig.store.enqueue(
        NewJob(
          id: 'p1',
          type: JobType.product,
          ownerId: 'u1',
          createdAt: SyncRig.now,
        ),
      );
      await rig.makeInvalid('p1', 'EXPIRED');
      await controller.start();
    });
    var opened = 0;

    await pump(tester, controller, () => opened++);
    await tester.tap(find.text('Necesita atención'));

    expect(opened, 1);
  });

  testWidgets('sin estado todavía queda el renglón «Sincronización»', (
    tester,
  ) async {
    var opened = 0;

    await pump(tester, null, () => opened++);
    expect(find.text('Sincronización'), findsOneWidget);
    await tester.tap(find.text('Sincronización'));

    expect(opened, 1);
  });

  testWidgets('a texto al 200 % no desborda', (tester) async {
    final rig = SyncRig();
    final controller = rig.controller();
    addTearDown(controller.dispose);
    await tester.runAsync(() => controller.start());

    await pump(tester, controller, () {}, textScale: 2.0);
    await pump(tester, null, () {}, textScale: 2.0);

    expect(tester.takeException(), isNull);
  });
}
