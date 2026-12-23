// test/presentation/widgets/original_photo_notice_dialog_test.dart
//
// El aviso «La foto original ya había llegado, así que la nueva no se envió.»
// (mobile#147): su marca, el diálogo y el cableado con Home.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/original_photo_notice.dart';
import 'package:gpg/presentation/widgets/original_photo_notice_dialog.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:hive_ce/hive.dart';

/// Un box en memoria: en un `testWidgets` el disco real no avanza con el reloj
/// falso.
final class _MemoryBox implements Box<dynamic> {
  final Map<dynamic, dynamic> data = {};

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      data.containsKey(key) ? data[key] : defaultValue;

  @override
  Future<void> put(dynamic key, dynamic value) async => data[key] = value;

  @override
  Future<void> delete(dynamic key) async => data.remove(key);

  @override
  Future<void> flush() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late OriginalPhotoNoticeStore store;

  setUp(() => store = OriginalPhotoNoticeStore(_MemoryBox()));

  Future<void> abrir(
    WidgetTester tester, {
    String userId = 'u1',
    ThemeData? theme,
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? GustaguaTheme.light,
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
                  showPendingOriginalPhotoNotice(context, store, userId),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('dice el texto y se borra al tocar «Entendido»', (tester) async {
    await store.save('u1');

    await abrir(tester);

    expect(
      find.text(
        'La foto original ya había llegado, así que la nueva no se envió.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(store.hasPendingFor('u1'), isFalse);
  });

  testWidgets('cerrado de otra forma, el aviso vuelve', (tester) async {
    await store.save('u1');
    await abrir(tester);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(store.hasPendingFor('u1'), isTrue);
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('dos avisos seguidos no apilan dos diálogos', (tester) async {
    await store.save('u1');
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );

    showPendingOriginalPhotoNotice(context, store, 'u1').ignore();
    showPendingOriginalPhotoNotice(context, store, 'u1').ignore();
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('sin marca, o con la de otro usuario, no muestra nada', (
    tester,
  ) async {
    await abrir(tester);
    expect(find.byType(AlertDialog), findsNothing);

    await store.save('otro');
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(store.hasPendingFor('otro'), isTrue);
  });

  for (final (nombre, theme) in [
    ('claro', GustaguaTheme.light),
    ('oscuro', GustaguaTheme.dark),
  ]) {
    testWidgets('texto al 200 % y pantalla chica, tema $nombre: sin desbordes '
        'y con el botón a mano', (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      await store.save('u1');

      await abrir(tester, theme: theme, textScale: 2);

      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await tester.ensureVisible(find.text('Entendido'));
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      semantics.dispose();
    });
  }

  test('las marcas de dos usuarios no se pisan', () async {
    await store.save('u1');
    await store.save('u2');
    await store.save('u1');

    await store.clear('u1');

    expect(store.hasPendingFor('u1'), isFalse);
    expect(store.hasPendingFor('u2'), isTrue);
  });

  test('cableado: Home avisa al momento y al arrancar; el motor marca y '
      'emite', () {
    final home = File(
      'lib/presentation/features/home/views/home_view.dart',
    ).readAsStringSync();
    final locator = File('lib/core/service_locator.dart').readAsStringSync();

    expect(home, contains('sl.originalPhotoNotices.listen'));
    expect(home, contains('await _noticeOriginalPhoto();'));
    expect(home, contains('showPendingOriginalPhotoNotice('));
    expect(locator, contains('onOriginalArrived: _onOriginalPhotoArrived'));
    expect(locator, contains('replaceDraftPhoto: _replaceDraftPhoto'));
  });
}
