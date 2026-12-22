// test/presentation/features/sync/sync_indicator_slot_test.dart
//
// El lugar del indicador global en Home (SYNC-32, mobile#73).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';

import 'fake_sync_engine.dart';

void main() {
  late SyncRig rig;
  late SyncStatusController controller;

  setUp(() {
    rig = SyncRig();
    controller = rig.controller();
  });
  tearDown(() => controller.dispose());

  Future<void> pump(
    WidgetTester tester, {
    required SyncStatusController? Function() resolve,
    required VoidCallback onTap,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SyncIndicatorSlot(resolve: resolve, onTap: onTap),
        ),
      ),
    );
  }

  testWidgets('con el estado listo muestra el indicador y lo abre al tocarlo', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await rig.enqueueReport('r1', photos: 2);
      await controller.start();
    });
    var taps = 0;

    await pump(tester, resolve: () => controller, onTap: () => taps++);
    await tester.tap(find.byType(SyncIndicatorBar));

    expect(find.textContaining('En el teléfono: 1 reporte por enviar'), findsOneWidget);
    expect(taps, 1);
  });

  testWidgets('hasta que haya estado no muestra nada, y lo muestra cuando llega', (
    tester,
  ) async {
    SyncStatusController? ready;
    await tester.runAsync(() => controller.start());

    await pump(tester, resolve: () => ready, onTap: () {});
    expect(find.byType(SyncIndicatorBar), findsNothing);

    ready = controller;
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(SyncIndicatorBar), findsOneWidget);
    expect(find.text('Todo enviado'), findsOneWidget);
  });

  testWidgets('un error al buscar el estado no rompe la pantalla', (tester) async {
    await pump(
      tester,
      resolve: () => throw StateError('servicios sin armar'),
      onTap: () {},
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(SyncIndicatorBar), findsNothing);
  });

  testWidgets('al cerrar la pantalla deja de buscar', (tester) async {
    var lookups = 0;
    await pump(
      tester,
      resolve: () {
        lookups++;
        return null;
      },
      onTap: () {},
    );
    await tester.pump(const Duration(seconds: 1));
    final seen = lookups;

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));

    expect(lookups, seen);
  });
}
