// test/presentation/widgets/background_upload_notice_dialog_test.dart
//
// mobile#90: el aviso de que la app apagó sola la subida en segundo plano. Dice
// qué pasó y qué hacer según el motivo, aparece una sola vez y no rompe con
// texto al 200 %.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/background_upload_preference.dart';
import 'package:gpg/presentation/features/settings/background_upload_texts.dart';
import 'package:gpg/presentation/widgets/background_upload_notice_dialog.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

class _Preference implements BackgroundUploadPreference {
  _Preference(this.notice);

  BackgroundUploadFailure? notice;
  Object? failTake;
  int takes = 0;

  @override
  Future<BackgroundUploadFailure?> takePendingNotice() async {
    takes++;
    final error = failTake;
    if (error != null) throw error;
    final n = notice;
    notice = null;
    return n;
  }

  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<void> setEnabled(bool enabled) async {}

  @override
  Future<void> disableAfterFailure(BackgroundUploadFailure reason) async {}
}

void main() {
  Future<void> open(
    WidgetTester tester,
    _Preference preference, {
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: GustaguaTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () =>
                  showPendingBackgroundUploadNotice(context, preference),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('el sistema no dejó iniciar el servicio: dice qué pasó y qué hacer', (
    tester,
  ) async {
    await open(tester, _Preference(BackgroundUploadFailure.startRefused));

    expect(find.text(kBackgroundUploadNoticeTitle), findsOneWidget);
    expect(
      find.textContaining('El teléfono no nos dejó seguir subiendo'),
      findsOneWidget,
    );
    expect(find.textContaining('solo con la app abierta'), findsOneWidget);
    expect(find.textContaining('encendé «Subir en segundo plano»'), findsOneWidget);
  });

  testWidgets('el servicio se cortó varias veces: lo dice en llano', (
    tester,
  ) async {
    await open(tester, _Preference(BackgroundUploadFailure.cutOff));

    expect(
      find.textContaining('se cortó varias veces seguidas'),
      findsOneWidget,
    );
  });

  testWidgets('«Entendido» lo cierra y no vuelve a aparecer', (tester) async {
    final preference = _Preference(BackgroundUploadFailure.cutOff);
    await open(tester, preference);

    await tester.tap(find.text(kBackgroundUploadNoticeButton));
    await tester.pumpAndSettle();
    expect(find.text(kBackgroundUploadNoticeTitle), findsNothing);

    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text(kBackgroundUploadNoticeTitle), findsNothing);
  });

  testWidgets('sin aviso pendiente no muestra nada', (tester) async {
    await open(tester, _Preference(null));

    expect(find.text(kBackgroundUploadNoticeTitle), findsNothing);
  });

  testWidgets('si no se puede leer el aviso, no rompe', (tester) async {
    final preference = _Preference(BackgroundUploadFailure.cutOff)
      ..failTake = StateError('prefs');
    await open(tester, preference);

    expect(find.text(kBackgroundUploadNoticeTitle), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('texto al 200 % en pantalla chica: el botón se alcanza', (
    tester,
  ) async {
    await open(
      tester,
      _Preference(BackgroundUploadFailure.startRefused),
      textScale: 2,
    );

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text(kBackgroundUploadNoticeButton));
    expect(find.text(kBackgroundUploadNoticeButton), findsOneWidget);
  });
}
