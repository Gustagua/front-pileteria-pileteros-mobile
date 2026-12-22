// test/presentation/features/settings/photo_wifi_only_tile_test.dart
//
// SYNC-33 (mobile#40): el ajuste «Subir fotos solo con Wi-Fi» en Configuración.
// Estados: leyendo, apagado, encendido, con fotos esperando (con los MB), no se
// pudo leer y no se pudo guardar. Casos límite: doble toque, falla al guardar
// (el interruptor vuelve a lo guardado y se vuelve a habilitar), dos cambios
// seguidos, volver y reentrar (lo guardado se conserva) y texto al 200 %.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/photo_policy/photo_upload_preference.dart';
import 'package:gpg/presentation/features/settings/viewmodels/photo_wifi_only_controller.dart';
import 'package:gpg/presentation/features/settings/widgets/photo_wifi_only_tile.dart';
import 'package:gpg/presentation/features/sync/sync_texts.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

class _FakePreference implements PhotoUploadPreference {
  _FakePreference();

  bool value = false;

  /// Si no es `null`, la próxima escritura espera a que se complete.
  Completer<void>? gate;
  Object? failRead;
  Object? failWrite;
  int writes = 0;

  @override
  Future<bool> isWifiOnly() async {
    final error = failRead;
    if (error != null) throw error;
    return value;
  }

  @override
  Future<void> setWifiOnly(bool v) async {
    writes++;
    final held = gate;
    if (held != null) {
      gate = null;
      await held.future;
    }
    final error = failWrite;
    if (error != null) {
      failWrite = null;
      throw error;
    }
    value = v;
  }
}

void main() {
  late _FakePreference preference;
  late InMemorySyncProgress progress;
  late int notified;

  setUp(() {
    preference = _FakePreference();
    progress = InMemorySyncProgress();
    notified = 0;
  });

  tearDown(() => progress.dispose());

  Widget app({double textScale = 1, Key? key}) => MaterialApp(
    theme: GustaguaTheme.light,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        child: PhotoWifiOnlyTile(
          key: key,
          preference: preference,
          progress: progress,
          onChanged: () => notified++,
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester, {double textScale = 1}) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app(textScale: textScale));
    await tester.pump();
    await tester.pump();
  }

  Finder switchTile() => find.byType(SwitchListTile);
  bool isOn(WidgetTester tester) =>
      tester.widget<SwitchListTile>(switchTile()).value;
  bool isEnabled(WidgetTester tester) =>
      tester.widget<SwitchListTile>(switchTile()).onChanged != null;

  group('estados', () {
    testWidgets('apagado: dice que las fotos suben con cualquier red', (
      tester,
    ) async {
      await open(tester);

      expect(find.text(kPhotosWifiOnlyTitle), findsOneWidget);
      expect(find.text(kPhotosWifiOnlyOffHint), findsOneWidget);
      expect(isOn(tester), isFalse);
      expect(isEnabled(tester), isTrue);
    });

    testWidgets('encendido: explica que reportes y visitas salen siempre', (
      tester,
    ) async {
      preference.value = true;
      await open(tester);

      expect(find.text(kPhotosWifiOnlyOnHint), findsOneWidget);
      expect(isOn(tester), isTrue);
      // Sin fotos esperando no hay aviso de MB.
      expect(find.textContaining('esperando Wi-Fi'), findsNothing);
    });

    testWidgets('leyendo: el interruptor no se puede tocar todavía', (
      tester,
    ) async {
      final gate = Completer<bool>();
      final slow = _SlowRead(gate);
      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: Scaffold(
            body: PhotoWifiOnlyTile(preference: slow, onChanged: () {}),
          ),
        ),
      );
      await tester.pump();

      expect(find.text(kPhotosWifiOnlyLoading), findsOneWidget);
      expect(isEnabled(tester), isFalse);

      gate.complete(true);
      await tester.pump();
      await tester.pump();

      expect(find.text(kPhotosWifiOnlyOnHint), findsOneWidget);
      expect(isOn(tester), isTrue);
      expect(isEnabled(tester), isTrue);
    });

    testWidgets('no se pudo leer: lo dice y no deja cambiarlo', (tester) async {
      preference.failRead = StateError('disco');
      await open(tester);

      expect(find.text(kPhotosWifiOnlyLoadFailed), findsOneWidget);
      expect(isEnabled(tester), isFalse);
    });

    testWidgets('con fotos esperando: dice cuántos MB quedan y qué hacer', (
      tester,
    ) async {
      preference.value = true;
      await open(tester);

      progress.publish(
        const SyncProgress(
          pendingJobs: 3,
          pendingBytes: 12 * 1024 * 1024 + 400 * 1024,
          photosWaitForWifi: true,
        ),
      );
      await tester.pump();

      expect(
        find.text(
          'Quedan 12,4 MB de fotos esperando Wi-Fi. Conectate a una red Wi-Fi o '
          'apagá esta opción para enviarlas.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('el aviso desaparece cuando las fotos pueden salir', (
      tester,
    ) async {
      preference.value = true;
      await open(tester);
      progress.publish(
        const SyncProgress(
          pendingJobs: 1,
          pendingBytes: 1024 * 1024,
          photosWaitForWifi: true,
        ),
      );
      await tester.pump();
      expect(find.textContaining('esperando Wi-Fi'), findsOneWidget);

      progress.publish(const SyncProgress(pendingJobs: 1, pendingBytes: 1024));
      await tester.pump();

      expect(find.textContaining('esperando Wi-Fi'), findsNothing);
    });

    testWidgets('sin el peso de las fotos no inventa una cifra', (
      tester,
    ) async {
      preference.value = true;
      await open(tester);

      progress.publish(
        const SyncProgress(pendingJobs: 1, photosWaitForWifi: true),
      );
      await tester.pump();

      expect(
        find.text(
          'Hay fotos esperando Wi-Fi. Conectate a una red Wi-Fi o apagá esta opción '
          'para enviarlas.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('apagado, un aviso viejo del motor no se muestra', (
      tester,
    ) async {
      await open(tester);

      progress.publish(
        const SyncProgress(
          pendingJobs: 1,
          pendingBytes: 1024,
          photosWaitForWifi: true,
        ),
      );
      await tester.pump();

      expect(find.textContaining('esperando Wi-Fi'), findsNothing);
    });
  });

  group('cambiar el ajuste', () {
    testWidgets('encender lo guarda y avisa al motor una vez', (tester) async {
      await open(tester);

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      expect(preference.value, isTrue);
      expect(isOn(tester), isTrue);
      expect(find.text(kPhotosWifiOnlyOnHint), findsOneWidget);
      expect(notified, 1);
    });

    testWidgets('apagar lo guarda y avisa al motor', (tester) async {
      preference.value = true;
      await open(tester);

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      expect(preference.value, isFalse);
      expect(notified, 1);
    });

    testWidgets('doble toque: se guarda una sola vez y el control se bloquea '
        'mientras tanto', (tester) async {
      await open(tester);
      preference.gate = Completer<void>();
      final gate = preference.gate!;

      await tester.tap(switchTile());
      await tester.pump();
      expect(isEnabled(tester), isFalse, reason: 'guardando');
      await tester.tap(switchTile(), warnIfMissed: false);
      await tester.pump();

      gate.complete();
      await tester.pump();
      await tester.pump();

      expect(preference.writes, 1);
      expect(preference.value, isTrue);
      expect(notified, 1);
      expect(isEnabled(tester), isTrue);
    });

    testWidgets('falla al guardar: vuelve a lo guardado, avisa y se puede '
        'reintentar', (tester) async {
      await open(tester);
      preference.failWrite = StateError('disco lleno');

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      expect(isOn(tester), isFalse, reason: 'sigue lo que estaba guardado');
      expect(isEnabled(tester), isTrue, reason: 'no queda trabado');
      expect(find.text(kPhotosWifiOnlySaveFailed), findsOneWidget);
      expect(notified, 0, reason: 'no cambió nada: el motor no se entera');

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      expect(preference.value, isTrue);
      expect(isOn(tester), isTrue);
      expect(notified, 1);
    });

    testWidgets('si avisar al motor falla, lo guardado queda y no se muestra '
        'un error', (tester) async {
      tester.view.physicalSize = const Size(360 * 3, 800 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: Scaffold(
            body: PhotoWifiOnlyTile(
              preference: preference,
              onChanged: () => throw StateError('motor sin arrancar'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      expect(preference.value, isTrue);
      expect(isOn(tester), isTrue);
      expect(find.text(kPhotosWifiOnlySaveFailed), findsNothing);
    });

    testWidgets('volver y reentrar: lo guardado se conserva', (tester) async {
      await open(tester);
      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.pump();

      expect(isOn(tester), isTrue);
    });

    testWidgets('cerrar la pantalla mientras se guarda no rompe nada', (
      tester,
    ) async {
      await open(tester);
      preference.gate = Completer<void>();
      final gate = preference.gate!;
      await tester.tap(switchTile());
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      gate.complete();
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(preference.value, isTrue);
    });
  });

  group('controlador', () {
    test('dos cambios seguidos antes de que termine el primero: el segundo no '
        'pisa al primero', () async {
      final c = PhotoWifiOnlyController(
        preference: preference,
        onChanged: () => notified++,
      );
      addTearDown(c.dispose);
      await c.start();
      preference.gate = Completer<void>();
      final gate = preference.gate!;

      final first = c.setWifiOnly(true);
      final second = c.setWifiOnly(false);
      gate.complete();

      expect(await first, isTrue);
      expect(await second, isFalse);
      expect(c.wifiOnly, isTrue);
      expect(preference.value, isTrue);
      expect(notified, 1);
    });

    test('pedir lo que ya está guardado no escribe ni avisa', () async {
      final c = PhotoWifiOnlyController(
        preference: preference,
        onChanged: () => notified++,
      );
      addTearDown(c.dispose);
      await c.start();

      expect(await c.setWifiOnly(false), isFalse);
      expect(preference.writes, 0);
      expect(notified, 0);
    });

    test('sin haber leído lo guardado no cambia nada', () async {
      final c = PhotoWifiOnlyController(
        preference: preference,
        onChanged: () => notified++,
      );
      addTearDown(c.dispose);

      expect(await c.setWifiOnly(true), isFalse);
      expect(preference.writes, 0);
    });

    test('start() otra vez reintenta la lectura que había fallado', () async {
      preference.failRead = StateError('disco');
      final c = PhotoWifiOnlyController(
        preference: preference,
        onChanged: () {},
      );
      addTearDown(c.dispose);
      await c.start();
      expect(c.loadFailed, isTrue);

      preference.failRead = null;
      preference.value = true;
      await c.start();

      expect(c.loadFailed, isFalse);
      expect(c.wifiOnly, isTrue);
    });
  });

  group('texto largo', () {
    testWidgets('al 200 % no desborda, con el aviso de MB incluido', (
      tester,
    ) async {
      preference.value = true;
      await open(tester, textScale: 2);
      progress.publish(
        const SyncProgress(
          pendingJobs: 40,
          pendingBytes: 1500 * 1024 * 1024,
          photosWaitForWifi: true,
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('1,5 GB'), findsOneWidget);
    });
  });
}

class _SlowRead implements PhotoUploadPreference {
  _SlowRead(this._read);

  final Completer<bool> _read;

  @override
  Future<bool> isWifiOnly() => _read.future;

  @override
  Future<void> setWifiOnly(bool value) async {}
}
