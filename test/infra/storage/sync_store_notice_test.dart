// test/infra/storage/sync_store_notice_test.dart
//
// SYNC-26 (mobile#42; decisión del orquestador del 21/12/2026, P1): la marca del
// aviso «no pudimos leer lo pendiente de envío» sobrevive a un reinicio hasta
// que el piletero toca «Entendido», y las mismas entradas ilegibles no avisan
// en cada arranque.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/sync_store_notice.dart';
import 'package:gpg/presentation/widgets/sync_store_notice_dialog.dart';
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
  bool containsKey(dynamic key) => data.containsKey(key);

  @override
  Future<void> flush() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late Box<dynamic> settings;
  late SyncStoreNoticeStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sync_store_notice_test_');
    Hive.init(dir.path);
    settings = await Hive.openBox<dynamic>('settings');
    store = SyncStoreNoticeStore(settings);
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('la marca', () {
    test('un almacén que abrió bien no deja aviso', () async {
      await store.registerOpening(quarantined: false, unreadable: 0);

      expect(store.hasPending, isFalse);
    });

    test('un archivo apartado deja el aviso, y sobrevive a un reinicio', () async {
      await store.registerOpening(quarantined: true, unreadable: 0);
      expect(store.hasPending, isTrue);

      await Hive.close();
      Hive.init(dir.path);
      final reopened = SyncStoreNoticeStore(
        await Hive.openBox<dynamic>('settings'),
      );
      expect(reopened.hasPending, isTrue);
    });

    test('entradas ilegibles avisan una vez; las mismas no avisan en cada '
        'arranque', () async {
      await store.registerOpening(quarantined: false, unreadable: 2);
      expect(store.hasPending, isTrue);
      await store.clear();

      await store.registerOpening(quarantined: false, unreadable: 2);

      expect(store.hasPending, isFalse);
    });

    test('si aparecen más entradas ilegibles, vuelve a avisar', () async {
      await store.registerOpening(quarantined: false, unreadable: 2);
      await store.clear();

      await store.registerOpening(quarantined: false, unreadable: 3);

      expect(store.hasPending, isTrue);
    });

    test('clear borra la marca', () async {
      await store.save(quarantined: true);
      await store.clear();

      expect(store.hasPending, isFalse);
    });
  });

  group('el aviso', () {
    late SyncStoreNoticeStore store;

    setUp(() => store = SyncStoreNoticeStore(_MemoryBox()));

    Future<void> abrir(
      WidgetTester tester, {
      double textScale = 1,
      void Function(Future<void> shown)? onShown,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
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
                    onShown?.call(showPendingSyncStoreNotice(context, store)),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
    }

    testWidgets('dice qué pasó y qué hacer, con el texto decidido', (tester) async {
      await store.save(quarantined: true);

      await abrir(tester, onShown: (_) {});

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

    testWidgets('«Entendido» borra la marca', (tester) async {
      await store.save(quarantined: true);
      await abrir(tester, onShown: (_) {});

      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(store.hasPending, isFalse);
    });

    testWidgets('sin marca no muestra nada', (tester) async {
      await abrir(tester, onShown: (_) {});

      expect(find.text('No pudimos leer lo pendiente de envío'), findsNothing);
    });

    testWidgets('con texto al 200 % no desborda y el botón sigue accesible',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await store.save(quarantined: true);

      await abrir(tester, textScale: 2, onShown: (_) {});

      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Entendido'));
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(find.text('No pudimos leer lo pendiente de envío'), findsNothing);
    });
  });
}
