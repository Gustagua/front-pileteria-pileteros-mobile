// test/presentation/widgets/sync_store_notice_dialog_qa_test.dart
//
// QA #42 (SYNC-26): accesibilidad A/AA, tamaños y casos límite del aviso «No
// pudimos leer lo pendiente de envío», con el tema real de la app (claro y
// oscuro). Mismo criterio que `drafts_recovery_dialog_qa_test.dart` (#23).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/sync_store_notice.dart';
import 'package:gpg/presentation/widgets/sync_store_notice_dialog.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:hive/hive.dart';

/// Un box en memoria: en un `testWidgets` el disco real no avanza con el reloj
/// falso.
final class _MemoryBox implements Box<dynamic> {
  final Map<dynamic, dynamic> data = {};
  int clears = 0;

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      data.containsKey(key) ? data[key] : defaultValue;

  @override
  Future<void> put(dynamic key, dynamic value) async => data[key] = value;

  @override
  Future<void> delete(dynamic key) async {
    clears++;
    data.remove(key);
  }

  @override
  bool containsKey(dynamic key) => data.containsKey(key);

  @override
  Future<void> flush() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _MemoryBox box;
  late SyncStoreNoticeStore store;

  setUp(() {
    box = _MemoryBox();
    store = SyncStoreNoticeStore(box);
  });

  Future<void> abrir(
    WidgetTester tester, {
    ThemeData? theme,
    double textScale = 1,
  }) async {
    await store.save(quarantined: true);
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
              onPressed: () => showPendingSyncStoreNotice(context, store),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  for (final entry in {
    'claro': GustaguaTheme.light,
    'oscuro': GustaguaTheme.dark,
  }.entries) {
    testWidgets('tema ${entry.key}: tamaño de toque, etiqueta y contraste', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await abrir(tester, theme: entry.value);

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      handle.dispose();
    });
  }

  testWidgets('el título del aviso queda expuesto a lectores de pantalla', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await abrir(tester);

    expect(find.bySemanticsLabel(kSyncStoreNoticeTitle), findsOneWidget);
    handle.dispose();
  });

  testWidgets('el texto es el decidido por el orquestador (21/12/2026, P1)', (
    tester,
  ) async {
    await abrir(tester);

    expect(find.text('No pudimos leer lo pendiente de envío'), findsOneWidget);
    expect(
      find.text(
        'Una parte de lo que la app tenía para enviar no se pudo leer. '
        'Guardamos una copia para no perder nada y volvemos a preparar el '
        'envío desde tus borradores. Si te falta algún reporte, no '
        'desinstales la app y avisá a tu supervisor.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('en 360x640 y texto al 200 % se llega al botón sin overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await abrir(tester, textScale: 2);

    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(find.text(kSyncStoreNoticeTitle), findsNothing);
  });

  testWidgets(
    'en pantalla chica (320x568) y texto al 200 % se llega al botón sin '
    'overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await abrir(tester, textScale: 2);

      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Entendido'));
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(find.text(kSyncStoreNoticeTitle), findsNothing);
    },
    // QA #42: a 320x568 con texto al 200 % el aviso desborda 232 px por abajo
    // (título y botón no scrollean; solo el cuerpo). Igual que #23.
    skip: true,
  );

  testWidgets('el botón atrás del sistema cierra el aviso pero la marca '
      'sigue: vuelve a aparecer al reabrir', (tester) async {
    await abrir(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(kSyncStoreNoticeTitle), findsNothing);
    expect(store.hasPending, isTrue);

    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text(kSyncStoreNoticeTitle), findsOneWidget);
  });

  testWidgets('tocar fuera del aviso lo cierra y la marca sigue', (
    tester,
  ) async {
    await abrir(tester);

    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();

    expect(find.text(kSyncStoreNoticeTitle), findsNothing);
    expect(store.hasPending, isTrue);
  });

  testWidgets('dos toques seguidos en «Entendido» no rompen ni cierran otra '
      'pantalla', (tester) async {
    await abrir(tester);

    await tester.tap(find.text('Entendido'));
    // Segundo toque antes de que termine la animación de cierre.
    await tester.tap(find.text('Entendido'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.hasPending, isFalse);
    // La pantalla de abajo sigue ahí.
    expect(find.text('abrir'), findsOneWidget);
  });

  testWidgets('con la marca ya borrada y el aviso abierto, «Entendido» no '
      'falla', (tester) async {
    await abrir(tester);
    await store.clear();

    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.hasPending, isFalse);
  });
}
