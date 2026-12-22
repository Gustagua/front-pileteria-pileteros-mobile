// test/presentation/features/sync/sync_fotos_wifi_test.dart
//
// SYNC-33 (mobile#40): la pantalla «Sincronización» explica por qué las fotos no
// salen con datos móviles: cuántos MB quedan y qué hacer. Solo con la
// preferencia «Subir fotos solo con Wi-Fi» activa y fotos pendientes.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import 'fake_sync_engine.dart';

void main() {
  late SyncRig rig;
  late SyncStatusController controller;

  setUp(() => rig = SyncRig());
  tearDown(() => controller.dispose());

  Future<void> open(WidgetTester tester, {double textScale = 1}) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    controller = rig.controller();
    await tester.pumpWidget(
      MaterialApp(
        theme: GustaguaTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: SyncView(controller: controller),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  final waiting = syncPhotosWaitForWifiText(8 * 1024 * 1024);

  testWidgets('fotos esperando el Wi-Fi: dice cuántos MB quedan y qué hacer', (
    tester,
  ) async {
    await rig.enqueueReport('r1', photos: 2);
    rig.progress.publish(
      const SyncProgress(
        pendingJobs: 3,
        pendingBytes: 8 * 1024 * 1024,
        photosWaitForWifi: true,
      ),
    );
    await open(tester);

    expect(find.text(waiting), findsOneWidget);
    expect(
      waiting,
      'Quedan 8,0 MB de fotos esperando Wi-Fi. Conectate a una red Wi-Fi o apagá '
      '«Subir fotos solo con Wi-Fi» en Configuración para enviarlas.',
    );
  });

  testWidgets('sin la preferencia (o con Wi-Fi) no hay aviso', (tester) async {
    await rig.enqueueReport('r1', photos: 2);
    rig.progress.publish(
      const SyncProgress(pendingJobs: 3, pendingBytes: 8 * 1024 * 1024),
    );
    await open(tester);

    expect(find.textContaining('esperando Wi-Fi'), findsNothing);
  });

  testWidgets('el aviso aparece y se va con los avisos del motor', (
    tester,
  ) async {
    await rig.enqueueReport('r1', photos: 2);
    await open(tester);
    expect(find.textContaining('esperando Wi-Fi'), findsNothing);

    rig.progress.publish(
      const SyncProgress(
        pendingJobs: 3,
        pendingBytes: 8 * 1024 * 1024,
        photosWaitForWifi: true,
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text(waiting), findsOneWidget);

    rig.progress.publish(
      const SyncProgress(pendingJobs: 3, pendingBytes: 8 * 1024 * 1024),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('esperando Wi-Fi'), findsNothing);
  });

  testWidgets(
    'el aviso convive con «Sincronizar ahora» y lista larga al 200 %',
    (tester) async {
      for (var i = 1; i <= 6; i++) {
        await rig.enqueueReport('r$i', photos: 3);
      }
      rig.progress.publish(
        const SyncProgress(
          pendingJobs: 24,
          pendingBytes: 72 * 1024 * 1024,
          photosWaitForWifi: true,
        ),
      );
      await open(tester, textScale: 2);

      // Al 200 % el encabezado ocupa casi toda la pantalla: el aviso está más
      // abajo, a un desplazamiento.
      await tester.scrollUntilVisible(
        find.textContaining('esperando Wi-Fi'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('esperando Wi-Fi'), findsOneWidget);
    },
  );
}
