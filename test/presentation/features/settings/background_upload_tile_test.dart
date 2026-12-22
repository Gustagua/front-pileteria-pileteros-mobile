// test/presentation/features/settings/background_upload_tile_test.dart
//
// mobile#90: el ajuste «Subir en segundo plano» (solo Android). Estados:
// leyendo, encendido, apagado, apagado por la app, no se pudo leer y no se pudo
// guardar. Casos límite: doble toque, falla al guardar (el interruptor queda en
// lo guardado y se vuelve a habilitar), dos cambios seguidos, volver y reentrar
// (lo guardado se conserva) y texto al 200 %.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/background_upload_preference.dart';
import 'package:gpg/presentation/features/settings/background_upload_texts.dart';
import 'package:gpg/presentation/features/settings/widgets/background_upload_tile.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

class _FakePreference implements BackgroundUploadPreference {
  bool value = true;
  BackgroundUploadFailure? notice;
  Completer<void>? gate;
  Object? failRead;
  Object? failWrite;
  int writes = 0;

  @override
  Future<bool> isEnabled() async {
    final error = failRead;
    if (error != null) throw error;
    return value;
  }

  @override
  Future<void> setEnabled(bool enabled) async {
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
    value = enabled;
    if (enabled) notice = null;
  }

  @override
  Future<void> disableAfterFailure(BackgroundUploadFailure reason) async {
    value = false;
    notice = reason;
  }

  @override
  Future<BackgroundUploadFailure?> takePendingNotice() async {
    final n = notice;
    notice = null;
    return n;
  }
}

void main() {
  late _FakePreference preference;
  late StreamController<BackgroundUploadFailure> fallbacks;

  setUp(() {
    preference = _FakePreference();
    fallbacks = StreamController<BackgroundUploadFailure>.broadcast();
  });

  tearDown(() => fallbacks.close());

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
        child: BackgroundUploadTile(
          key: key,
          preference: preference,
          fallbacks: fallbacks.stream,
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
    testWidgets('por defecto está encendido y explica qué hace', (
      tester,
    ) async {
      await open(tester);

      expect(find.text(kBackgroundUploadTitle), findsOneWidget);
      expect(find.text(kBackgroundUploadOnHint), findsOneWidget);
      expect(isOn(tester), isTrue);
      expect(isEnabled(tester), isTrue);
    });

    testWidgets('apagado: dice que se sube solo con la app abierta', (
      tester,
    ) async {
      preference.value = false;
      await open(tester);

      expect(find.text(kBackgroundUploadOffHint), findsOneWidget);
      expect(isOn(tester), isFalse);
    });

    testWidgets('leyendo: el interruptor no se puede tocar todavía', (
      tester,
    ) async {
      final slow = _SlowRead();
      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: Scaffold(body: BackgroundUploadTile(preference: slow)),
        ),
      );
      await tester.pump();

      expect(find.text(kBackgroundUploadLoading), findsOneWidget);
      expect(isEnabled(tester), isFalse);

      slow.gate.complete(true);
      await tester.pump();
      await tester.pump();
      expect(isEnabled(tester), isTrue);
    });

    testWidgets('no se pudo leer: avisa y no deja cambiarlo', (tester) async {
      preference.failRead = StateError('prefs');
      await open(tester);

      expect(find.text(kBackgroundUploadLoadFailed), findsOneWidget);
      expect(isEnabled(tester), isFalse);
    });
  });

  group('cambios', () {
    testWidgets('apagarlo y volver a encenderlo queda guardado', (
      tester,
    ) async {
      await open(tester);

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();
      expect(preference.value, isFalse);
      expect(isOn(tester), isFalse);
      expect(find.text(kBackgroundUploadOffHint), findsOneWidget);

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();
      expect(preference.value, isTrue);
      expect(isOn(tester), isTrue);
    });

    testWidgets('doble toque: mientras guarda no hay un segundo cambio', (
      tester,
    ) async {
      await open(tester);
      final gate = Completer<void>();
      preference.gate = gate;

      await tester.tap(switchTile());
      await tester.pump();
      expect(isEnabled(tester), isFalse);
      await tester.tap(switchTile(), warnIfMissed: false);
      await tester.pump();

      expect(preference.writes, 1);

      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(isEnabled(tester), isTrue);
      expect(preference.value, isFalse);
    });

    testWidgets('si no se pudo guardar queda en lo guardado y avisa', (
      tester,
    ) async {
      await open(tester);
      preference.failWrite = StateError('disco');

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      expect(isOn(tester), isTrue, reason: 'sigue en lo que estaba guardado');
      expect(isEnabled(tester), isTrue, reason: 'se puede volver a intentar');
      expect(find.text(kBackgroundUploadSaveFailed), findsOneWidget);

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();
      expect(preference.value, isFalse);
      expect(isOn(tester), isFalse);
    });

    testWidgets('dos cambios seguidos terminan en lo último que se tocó', (
      tester,
    ) async {
      await open(tester);

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();
      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      expect(preference.writes, 2);
      expect(preference.value, isTrue);
      expect(isOn(tester), isTrue);
    });

    testWidgets('volver a la pantalla conserva lo guardado', (tester) async {
      await open(tester);
      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(key: UniqueKey()));
      await tester.pump();
      await tester.pump();

      expect(isOn(tester), isFalse);
      expect(find.text(kBackgroundUploadOffHint), findsOneWidget);
    });
  });

  group('la app lo apaga sola', () {
    testWidgets('con la pantalla abierta el interruptor pasa a apagado', (
      tester,
    ) async {
      await open(tester);
      expect(isOn(tester), isTrue);

      await preference.disableAfterFailure(BackgroundUploadFailure.cutOff);
      fallbacks.add(BackgroundUploadFailure.cutOff);
      await tester.pump();
      await tester.pump();

      expect(isOn(tester), isFalse);
      expect(find.textContaining(kBackgroundUploadAutoOffHint), findsOneWidget);
    });

    testWidgets('al volver a encenderlo desaparece el aviso del apagado', (
      tester,
    ) async {
      await open(tester);
      await preference.disableAfterFailure(BackgroundUploadFailure.startRefused);
      fallbacks.add(BackgroundUploadFailure.startRefused);
      await tester.pump();
      await tester.pump();

      await tester.tap(switchTile());
      await tester.pump();
      await tester.pump();

      expect(isOn(tester), isTrue);
      expect(find.textContaining(kBackgroundUploadAutoOffHint), findsNothing);
      expect(find.text(kBackgroundUploadOnHint), findsOneWidget);
    });
  });

  testWidgets('texto al 200 %: no desborda', (tester) async {
    await open(tester, textScale: 2);

    expect(tester.takeException(), isNull);
    expect(find.text(kBackgroundUploadTitle), findsOneWidget);
  });
}

class _SlowRead implements BackgroundUploadPreference {
  final Completer<bool> gate = Completer<bool>();

  @override
  Future<bool> isEnabled() => gate.future;

  @override
  Future<void> setEnabled(bool enabled) async {}

  @override
  Future<void> disableAfterFailure(BackgroundUploadFailure reason) async {}

  @override
  Future<BackgroundUploadFailure?> takePendingNotice() async => null;
}
